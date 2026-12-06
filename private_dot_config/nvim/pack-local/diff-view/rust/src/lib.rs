//! diff-view core: line/word diff engine and branch index for Neovim (LuaJIT FFI).
//! Zero dependencies, no I/O. `unsafe` only turns validated pointers and lengths from
//! Lua into references and slices (this file); everything else is safe Rust.
//! Protocol: lua/diff_view/engine/ffi.lua.

pub mod branch;
pub mod diff;
pub mod doc;
pub mod hash;
pub mod intern;
pub mod myers;
pub mod pair;
#[cfg(test)]
mod testutil;
#[cfg(test)]
mod tests;

use std::cell::RefCell;

use branch::BranchIndex;
use diff::{diff_docs, DiffScratch, Hunk};
use doc::Doc;
use pair::{pair_block, word_ranges, PairScratch};

pub const ABI: u32 = 1;

pub const REC_HUNK: i32 = 1;
pub const REC_PAIR: i32 = 2;
pub const REC_OLD_RANGE: i32 = 3;
pub const REC_NEW_RANGE: i32 = 4;

#[derive(Default)]
struct Scratch {
    diff: DiffScratch,
    pair: PairScratch,
    hunks: Vec<Hunk>,
    pairs: Vec<(usize, usize)>,
    ro: Vec<(u32, u32)>,
    rn: Vec<(u32, u32)>,
}

thread_local! {
    static SCRATCH: RefCell<Scratch> = RefCell::new(Scratch::default());
}

/// Compute the records of old → new into `out` (5 x i32 per record).
pub fn compute(old: &Doc, new: &Doc, max_cost: usize, word_max: usize, out: &mut Vec<i32>) {
    SCRATCH.with(|cell| {
        let mut guard = cell.borrow_mut();
        let s = &mut *guard;
        out.clear();
        diff_docs(old, new, max_cost.max(1), &mut s.diff, &mut s.hunks);
        for hi in 0..s.hunks.len() {
            let h = s.hunks[hi];
            let os = if h.oc > 0 { h.os + 1 } else { h.os };
            let ns = if h.nc > 0 { h.ns + 1 } else { h.ns };
            out.extend_from_slice(&[REC_HUNK, os as i32, h.oc as i32, ns as i32, h.nc as i32]);
            if h.oc == 0 || h.nc == 0 || h.oc > word_max || h.nc > word_max {
                continue;
            }
            pair_block(old, new, h.os, h.oc, h.ns, h.nc, &mut s.pair, &mut s.pairs);
            for &(ol, nl) in &s.pairs {
                out.extend_from_slice(&[REC_PAIR, ol as i32 + 1, nl as i32 + 1, 0, 0]);
            }
            for k in 0..s.pairs.len() {
                let (ol, nl) = s.pairs[k];
                word_ranges(old.line(ol), new.line(nl), max_cost, &mut s.pair, &mut s.ro, &mut s.rn);
                for &(bs, be) in &s.ro {
                    out.extend_from_slice(&[REC_OLD_RANGE, ol as i32 + 1, bs as i32, be as i32, 0]);
                }
                for &(bs, be) in &s.rn {
                    out.extend_from_slice(&[REC_NEW_RANGE, nl as i32 + 1, bs as i32, be as i32, 0]);
                }
            }
        }
        let used = old.len() + new.len();
        s.diff.shrink(used);
        s.pair.shrink(used);
        if s.hunks.capacity() > 4096 && s.hunks.len() * 4 < s.hunks.capacity() {
            s.hunks = Vec::new();
        }
    });
}

// ---------------------------------------------------------------------------------
// FFI boundary
// ---------------------------------------------------------------------------------

/// # Safety
/// `p` must be NULL or a pointer returned by `dv_doc_new` and not yet freed.
unsafe fn doc_ref<'a>(p: *const Doc) -> Option<&'a Doc> {
    if p.is_null() || (p as usize) % std::mem::align_of::<Doc>() != 0 {
        return None;
    }
    // SAFETY: non-null, aligned, and by contract a live Doc from dv_doc_new.
    let d = unsafe { &*p };
    (d.magic == doc::MAGIC).then_some(d)
}

/// # Safety
/// Same as `doc_ref`.
unsafe fn doc_mut<'a>(p: *mut Doc) -> Option<&'a mut Doc> {
    if p.is_null() || (p as usize) % std::mem::align_of::<Doc>() != 0 {
        return None;
    }
    // SAFETY: as above; Lua never uses one document from two threads.
    let d = unsafe { &mut *p };
    (d.magic == doc::MAGIC).then_some(d)
}

/// # Safety
/// `p` must point to `len` readable bytes (or be anything when len == 0).
unsafe fn bytes<'a>(p: *const u8, len: usize) -> Option<&'a [u8]> {
    if len == 0 {
        return Some(&[]);
    }
    if p.is_null() || len > isize::MAX as usize {
        return None;
    }
    // SAFETY: caller passes a Lua string pointer and its exact length.
    Some(unsafe { std::slice::from_raw_parts(p, len) })
}

/// # Safety
/// `p` must be NULL or a pointer returned by `dv_bi_new` and not yet freed.
unsafe fn bi_mut<'a>(p: *mut BranchIndex) -> Option<&'a mut BranchIndex> {
    if p.is_null() || (p as usize) % std::mem::align_of::<BranchIndex>() != 0 {
        return None;
    }
    // SAFETY: by contract a live BranchIndex from dv_bi_new.
    let b = unsafe { &mut *p };
    (b.magic == branch::MAGIC).then_some(b)
}

#[no_mangle]
pub extern "C" fn dv_abi_version() -> u32 {
    ABI
}

#[no_mangle]
pub extern "C" fn dv_doc_new() -> *mut Doc {
    Box::into_raw(Box::new(Doc::new()))
}

/// # Safety
/// See `doc_mut` and `bytes`.
#[no_mangle]
pub unsafe extern "C" fn dv_doc_set(doc: *mut Doc, text: *const u8, len: usize) -> i32 {
    let (Some(d), Some(t)) = (unsafe { doc_mut(doc) }, unsafe { bytes(text, len) }) else {
        return -1;
    };
    match d.set(t) {
        Ok(n) if n <= i32::MAX as usize => n as i32,
        _ => -2,
    }
}

/// # Safety
/// See `doc_mut` and `bytes`.
#[no_mangle]
pub unsafe extern "C" fn dv_doc_splice(doc: *mut Doc, first: i32, old_count: i32, text: *const u8, len: usize) -> i32 {
    let (Some(d), Some(t)) = (unsafe { doc_mut(doc) }, unsafe { bytes(text, len) }) else {
        return -1;
    };
    if first < 0 || old_count < 0 || first as usize > d.len() || (first as usize + old_count as usize) > d.len() {
        return -1;
    }
    match d.splice(first as usize, old_count as usize, t) {
        Ok(n) if n <= i32::MAX as usize => n as i32,
        _ => -2,
    }
}

/// # Safety
/// See `doc_ref`.
#[no_mangle]
pub unsafe extern "C" fn dv_doc_line_count(doc: *const Doc) -> i32 {
    match unsafe { doc_ref(doc) } {
        Some(d) => d.len().min(i32::MAX as usize) as i32,
        None => -1,
    }
}

/// # Safety
/// `doc` must be NULL or from `dv_doc_new`; it must not be used afterwards.
#[no_mangle]
pub unsafe extern "C" fn dv_doc_free(doc: *mut Doc) {
    if let Some(d) = unsafe { doc_mut(doc) } {
        d.magic = 0;
        // SAFETY: allocated by Box::into_raw in dv_doc_new, freed once (magic cleared).
        drop(unsafe { Box::from_raw(doc) });
    }
}

/// # Safety
/// See `doc_ref` / `doc_mut`; `old` and `new` must be different documents.
#[no_mangle]
pub unsafe extern "C" fn dv_diff(old: *const Doc, new: *mut Doc, max_cost: i32, word_max: i32) -> i32 {
    if std::ptr::eq(old, new) {
        return -1;
    }
    let (Some(o), Some(n)) = (unsafe { doc_ref(old) }, unsafe { doc_mut(new) }) else {
        return -1;
    };
    let mut out = std::mem::take(&mut n.result);
    compute(o, n, max_cost.max(1) as usize, word_max.max(0) as usize, &mut out);
    let count = out.len() / 5;
    n.result = out;
    if count > i32::MAX as usize {
        return -2;
    }
    count as i32
}

/// # Safety
/// See `doc_ref`.
#[no_mangle]
pub unsafe extern "C" fn dv_result(new: *const Doc) -> *const i32 {
    match unsafe { doc_ref(new) } {
        Some(d) => d.result.as_ptr(),
        None => std::ptr::null(),
    }
}

/// # Safety
/// See `bytes`.
#[no_mangle]
pub unsafe extern "C" fn dv_bi_new(tips: *const u8, len: usize, count: i32) -> *mut BranchIndex {
    let Some(t) = (unsafe { bytes(tips, len) }) else {
        return std::ptr::null_mut();
    };
    match BranchIndex::new(t) {
        Some(bi) if count < 0 || count as usize == t.split(|c| c.is_ascii_whitespace()).filter(|x| !x.is_empty()).count() => {
            Box::into_raw(Box::new(bi))
        }
        _ => std::ptr::null_mut(),
    }
}

/// # Safety
/// See `bi_mut` and `bytes`.
#[no_mangle]
pub unsafe extern "C" fn dv_bi_targets(bi: *mut BranchIndex, hex: *const u8, len: usize, _count: i32) -> i32 {
    let (Some(b), Some(t)) = (unsafe { bi_mut(bi) }, unsafe { bytes(hex, len) }) else {
        return -1;
    };
    match b.add_targets(t) {
        Some(n) => n.min(i32::MAX as usize) as i32,
        None => -1,
    }
}

/// # Safety
/// See `bi_mut` and `bytes`.
#[no_mangle]
pub unsafe extern "C" fn dv_bi_feed(bi: *mut BranchIndex, data: *const u8, len: usize) -> i32 {
    let (Some(b), Some(d)) = (unsafe { bi_mut(bi) }, unsafe { bytes(data, len) }) else {
        return -1;
    };
    match b.feed(d) {
        Some(true) => 1,
        Some(false) => 0,
        None => -1,
    }
}

/// # Safety
/// See `bi_mut`; `out` must have room for `cap` int32 values.
#[no_mangle]
pub unsafe extern "C" fn dv_bi_result(bi: *const BranchIndex, target: i32, out: *mut i32, cap: i32) -> i32 {
    let Some(b) = (unsafe { bi_mut(bi as *mut BranchIndex) }) else {
        return -1;
    };
    if target < 0 {
        return -1;
    }
    let Some(res) = b.result(target as usize) else {
        return -1;
    };
    if (res.len() as i64) > cap as i64 || (cap > 0 && out.is_null()) {
        return -(res.len().min(i32::MAX as usize) as i32) - 1;
    }
    if !res.is_empty() {
        // SAFETY: out has room for cap >= res.len() values (checked above).
        let dst = unsafe { std::slice::from_raw_parts_mut(out, res.len()) };
        dst.copy_from_slice(res);
    }
    res.len() as i32
}

/// # Safety
/// `bi` must be NULL or from `dv_bi_new`; it must not be used afterwards.
#[no_mangle]
pub unsafe extern "C" fn dv_bi_free(bi: *mut BranchIndex) {
    if let Some(b) = unsafe { bi_mut(bi) } {
        b.magic = 0;
        // SAFETY: allocated by Box::into_raw in dv_bi_new, freed once.
        drop(unsafe { Box::from_raw(bi) });
    }
}

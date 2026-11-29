//! Block-level line scanner. Twin of lua/md_render/scan.lua.
//! Output: 4 i32 per line (kind, aux, c1, c2), 0-based byte columns.
use crate::table::{delimiter, split};

pub const NONE: i32 = 0;
pub const HEADING: i32 = 1;
pub const FENCE_OPEN: i32 = 2;
pub const FENCE_BODY: i32 = 3;
pub const FENCE_CLOSE: i32 = 4;
pub const LIST: i32 = 5;
pub const CHECKBOX: i32 = 6;
pub const QUOTE: i32 = 7;
pub const CALLOUT: i32 = 8;
pub const HR: i32 = 9;
pub const TABLE: i32 = 10;
pub const FRONT: i32 = 11;

fn callout_id(name: &[u8]) -> i32 {
    let lower: Vec<u8> = name.iter().map(|b| b.to_ascii_lowercase()).collect();
    match lower.as_slice() {
        b"note" => 1,
        b"tip" => 2,
        b"important" => 3,
        b"warning" => 4,
        b"caution" => 5,
        b"abstract" | b"summary" | b"tldr" => 6,
        b"info" => 7,
        b"todo" => 8,
        b"success" | b"check" | b"done" => 9,
        b"question" | b"help" | b"faq" => 10,
        b"failure" | b"fail" | b"missing" => 11,
        b"danger" | b"error" => 12,
        b"bug" => 13,
        b"example" => 14,
        b"quote" | b"cite" => 15,
        _ => 1,
    }
}

fn lead_spaces(l: &[u8]) -> usize {
    l.iter().take_while(|&&b| b == b' ').count()
}

fn is_blank(l: &[u8]) -> bool {
    l.iter().all(|&b| b == b' ' || b == b'\t')
}

fn is_lua_space(b: u8) -> bool {
    matches!(b, b' ' | b'\t' | b'\n' | b'\r' | 11 | 12)
}

fn fence_open(l: &[u8]) -> Option<(u8, usize, usize, usize)> {
    let ind = lead_spaces(l);
    if ind > 3 {
        return None;
    }
    let ch = *l.get(ind)?;
    if ch != b'`' && ch != b'~' {
        return None;
    }
    let r = l[ind..].iter().take_while(|&&b| b == ch).count();
    if r < 3 {
        return None;
    }
    let rest = ind + r;
    if ch == b'`' && l[rest..].contains(&b'`') {
        return None;
    }
    let mut info = rest;
    while info < l.len() && (l[info] == b' ' || l[info] == b'\t') {
        info += 1;
    }
    Some((ch, r, ind, info))
}

fn fence_close(l: &[u8], ch: u8, len: usize) -> Option<(usize, usize)> {
    let ind = lead_spaces(l);
    if ind > 3 || l.get(ind) != Some(&ch) {
        return None;
    }
    let r = l[ind..].iter().take_while(|&&b| b == ch).count();
    if r < len {
        return None;
    }
    if l[ind + r..].iter().any(|&b| b != b' ' && b != b'\t') {
        return None;
    }
    Some((ind, ind + r))
}

fn heading(l: &[u8]) -> Option<(usize, usize, usize)> {
    let ind = lead_spaces(l);
    if ind > 3 {
        return None;
    }
    let r = l[ind..].iter().take_while(|&&b| b == b'#').count();
    if !(1..=6).contains(&r) {
        return None;
    }
    match l.get(ind + r) {
        None | Some(b' ') | Some(b'\t') => Some((r, ind, ind + r)),
        _ => None,
    }
}

fn hr(l: &[u8]) -> Option<(usize, usize)> {
    let ind = lead_spaces(l);
    if ind > 3 {
        return None;
    }
    let ch = *l.get(ind)?;
    if ch != b'-' && ch != b'*' && ch != b'_' {
        return None;
    }
    let mut count = 0;
    for &b in &l[ind..] {
        if b == ch {
            count += 1;
        } else if b != b' ' && b != b'\t' {
            return None;
        }
    }
    if count < 3 {
        return None;
    }
    Some((ind, l.len()))
}

fn has_pipe(l: &[u8]) -> bool {
    (0..l.len()).any(|k| l[k] == b'|' && (k == 0 || l[k - 1] != b'\\'))
}

fn list_item(l: &[u8]) -> Option<(i32, i32, i32, i32)> {
    let mut k = 0;
    while k < l.len() && (l[k] == b' ' || l[k] == b'\t') {
        k += 1;
    }
    let b = *l.get(k)?;
    let (mstart, mend, aux);
    if b == b'-' || b == b'*' || b == b'+' {
        mstart = k;
        mend = k; // inclusive
        aux = b as i32;
    } else if b.is_ascii_digit() {
        let mut d = k;
        while d < l.len() && l[d].is_ascii_digit() {
            d += 1;
        }
        if d - k > 9 {
            return None;
        }
        match l.get(d) {
            Some(b'.') | Some(b')') => {}
            _ => return None,
        }
        mstart = k;
        mend = d;
        aux = 0;
    } else {
        return None;
    }
    match l.get(mend + 1) {
        None | Some(b' ') | Some(b'\t') => {}
        _ => return None,
    }
    let mut q = mend + 1;
    while q < l.len() && (l[q] == b' ' || l[q] == b'\t') {
        q += 1;
    }
    if q > mend + 1 && l.get(q) == Some(&b'[') && l.get(q + 2) == Some(&b']') {
        let st = l[q + 1];
        let tail = l.get(q + 3).copied();
        if matches!(st, b' ' | b'x' | b'X' | b'.' | b'o' | b'-') && matches!(tail, None | Some(b' ') | Some(b'\t')) {
            return Some((CHECKBOX, st as i32, mstart as i32, q as i32));
        }
    }
    Some((LIST, aux, mstart as i32, (mend + 1) as i32))
}

fn callout(l: &[u8], ind: usize) -> Option<(i32, i32)> {
    let mut k = ind + 1;
    if l.get(k) == Some(&b' ') {
        k += 1;
    }
    if l.get(k) != Some(&b'[') || l.get(k + 1) != Some(&b'!') {
        return None;
    }
    let e = k + 2 + l.get(k + 2..)?.iter().position(|&b| b == b']')?;
    let name = &l[k + 2..e];
    if name.is_empty() || !name.iter().all(|&b| b.is_ascii_alphabetic() || b == b'-') {
        return None;
    }
    Some((callout_id(name), k as i32))
}

fn front_open(l: &[u8]) -> Option<u8> {
    if l.len() >= 3 && (&l[..3] == b"---" || &l[..3] == b"+++") && l[3..].iter().all(|&b| is_lua_space(b)) {
        Some(l[0])
    } else {
        None
    }
}

fn front_close(l: &[u8], open: u8) -> bool {
    if l.len() < 3 || !l[3..].iter().all(|&b| is_lua_space(b)) {
        return false;
    }
    if open == b'-' {
        l[..3].iter().all(|&b| b == b'-' || b == b'.')
    } else {
        &l[..3] == b"+++"
    }
}

pub fn scan(lines: &[&[u8]]) -> Vec<i32> {
    let n = lines.len();
    let mut out = vec![0i32; n * 4];
    let put = |out: &mut Vec<i32>, i: usize, kind: i32, aux: i32, c1: i32, c2: i32| {
        let b = i * 4;
        out[b] = kind;
        out[b + 1] = aux;
        out[b + 2] = c1;
        out[b + 3] = c2;
    };
    let mut i = 0usize;
    if n > 0 {
        if let Some(open) = front_open(lines[0]) {
            for j in 1..n {
                if front_close(lines[j], open) {
                    for k in 0..=j {
                        put(&mut out, k, FRONT, 0, 0, 0);
                    }
                    i = j + 1;
                    break;
                }
            }
        }
    }
    let mut fence: Option<(u8, usize)> = None;
    let mut callout_type = 0i32;
    let mut in_table = false;
    while i < n {
        let line = lines[i];
        if let Some((fch, flen)) = fence {
            if let Some((c1, c2)) = fence_close(line, fch, flen) {
                put(&mut out, i, FENCE_CLOSE, 0, c1 as i32, c2 as i32);
                fence = None;
            } else {
                put(&mut out, i, FENCE_BODY, 0, 0, 0);
            }
        } else if is_blank(line) {
            put(&mut out, i, NONE, 0, 0, 0);
            callout_type = 0;
            in_table = false;
        } else {
            let mut done = false;
            if let Some((ch, r, c1, c2)) = fence_open(line) {
                put(&mut out, i, FENCE_OPEN, 0, c1 as i32, c2 as i32);
                fence = Some((ch, r));
                callout_type = 0;
                in_table = false;
                done = true;
            }
            if !done {
                if let Some((lvl, h1, h2)) = heading(line) {
                    put(&mut out, i, HEADING, lvl as i32, h1 as i32, h2 as i32);
                    callout_type = 0;
                    in_table = false;
                    done = true;
                }
            }
            if !done && in_table {
                if has_pipe(line) {
                    put(&mut out, i, TABLE, 0, 0, 0);
                    done = true;
                } else {
                    in_table = false;
                }
            }
            if !done && i + 1 < n && has_pipe(line) {
                if let Some((dcells, _)) = delimiter(lines[i + 1]) {
                    if let Some(hcells) = split(line) {
                        if hcells.len() == dcells.len() {
                            put(&mut out, i, TABLE, 1, 0, 0);
                            put(&mut out, i + 1, TABLE, 2, 0, 0);
                            in_table = true;
                            callout_type = 0;
                            i += 1;
                            done = true;
                        }
                    }
                }
            }
            if !done {
                if let Some((a, b)) = hr(line) {
                    put(&mut out, i, HR, 0, a as i32, b as i32);
                    callout_type = 0;
                    done = true;
                }
            }
            if !done {
                let ind = lead_spaces(line);
                if ind <= 3 && line.get(ind) == Some(&b'>') {
                    if let Some((t, col)) = callout(line, ind) {
                        callout_type = t;
                        put(&mut out, i, CALLOUT, t, ind as i32, col);
                    } else {
                        put(&mut out, i, QUOTE, callout_type, ind as i32, 0);
                    }
                    done = true;
                } else {
                    callout_type = 0;
                }
            }
            if !done {
                match list_item(line) {
                    Some((kind, aux, l1, l2)) => put(&mut out, i, kind, aux, l1, l2),
                    None => put(&mut out, i, NONE, 0, 0, 0),
                }
            }
        }
        i += 1;
    }
    out
}

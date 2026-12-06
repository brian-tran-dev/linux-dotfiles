//! Line pairing inside a changed block and word/character ranges of paired lines.
//! Mirrors lua/diff_view/engine/lua.lua (the reference): permille similarity over
//! sorted non-whitespace token ids, DP for blocks up to 64x64, greedy banded pairing
//! above; token diff (trim + Myers), char refine for single-token changes, merge of
//! ranges separated by fewer than 3 bytes.

use crate::doc::Doc;
use crate::hash::{hash_bytes, seed};
use crate::intern::Intern;
use crate::myers::{myers, MyersScratch};

pub const PAIR_MIN: i32 = 400;
pub const DP_MAX: usize = 64;
pub const BAND: isize = 8;
pub const NOISE: u32 = 3;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    Word,
    Space,
    Punct,
}

#[inline]
fn is_word(c: u8) -> bool {
    c >= 0x80 || c.is_ascii_alphanumeric() || c == b'_'
}

#[inline]
fn is_space(c: u8) -> bool {
    c == b' ' || c == b'\t' || c == b'\r' || c == 0x0b || c == 0x0c
}

/// Tokens of a line as (start, end, kind), byte offsets relative to the line.
pub fn tokenize(s: &[u8], out: &mut Vec<(u32, u32, Kind)>) {
    out.clear();
    let mut i = 0;
    while i < s.len() {
        let c = s[i];
        let (j, k) = if is_word(c) {
            let mut j = i + 1;
            while j < s.len() && is_word(s[j]) {
                j += 1;
            }
            (j, Kind::Word)
        } else if is_space(c) {
            let mut j = i + 1;
            while j < s.len() && is_space(s[j]) {
                j += 1;
            }
            (j, Kind::Space)
        } else {
            (i + 1, Kind::Punct)
        };
        out.push((i as u32, j as u32, k));
        i = j;
    }
}

#[derive(Default)]
pub struct PairScratch {
    pub intern: Intern,
    toks: Vec<(u32, u32, Kind)>,
    toks_b: Vec<(u32, u32, Kind)>,
    sim: Vec<u32>,
    sim_off: Vec<u32>,
    dp: Vec<i32>,
    sc: Vec<i32>,
    ta: Vec<u32>,
    tb: Vec<u32>,
    chg_a: Vec<u8>,
    chg_b: Vec<u8>,
    pub myers: MyersScratch,
}

impl PairScratch {
    pub fn shrink(&mut self, used: usize) {
        self.intern.shrink(used);
        self.myers.shrink(used);
        if self.dp.capacity() > (DP_MAX + 1) * (DP_MAX + 1) * 4 {
            self.dp = Vec::new();
            self.sc = Vec::new();
        }
        let cap = used.max(256) * 4;
        if self.sim.capacity() > cap {
            self.sim = Vec::new();
            self.sim_off = Vec::new();
        }
    }
}

fn score(a: &[u32], b: &[u32]) -> i32 {
    let (na, nb) = (a.len(), b.len());
    if na + nb == 0 {
        return 1000;
    }
    let (mut i, mut j, mut shared) = (0, 0, 0usize);
    while i < na && j < nb {
        if a[i] == b[j] {
            shared += 1;
            i += 1;
            j += 1;
        } else if a[i] < b[j] {
            i += 1;
        } else {
            j += 1;
        }
    }
    ((2000 * shared) / (na + nb)) as i32
}

/// In-order pairs (old_line, new_line), 0-based absolute, for the block
/// a[os..os+oc] / b[ns..ns+nc].
pub fn pair_block(a: &Doc, b: &Doc, os: usize, oc: usize, ns: usize, nc: usize, s: &mut PairScratch, out: &mut Vec<(usize, usize)>) {
    out.clear();
    let sd = seed();
    let bufs = [&a.bytes[..], &b.bytes[..]];
    // token budget estimate for the intern table
    let mut est = 0usize;
    for i in 0..oc {
        est += a.span(os + i).1 as usize + 1;
    }
    for j in 0..nc {
        est += b.span(ns + j).1 as usize + 1;
    }
    s.intern.reset(est);
    s.sim.clear();
    s.sim_off.clear();
    s.sim_off.push(0);
    for side in 0..2u8 {
        let (doc, start, count) = if side == 0 { (a, os, oc) } else { (b, ns, nc) };
        for l in start..start + count {
            let (st, _) = doc.span(l);
            tokenize(doc.line(l), &mut s.toks);
            let from = s.sim.len();
            for &(ts, te, k) in &s.toks {
                if k == Kind::Space {
                    continue;
                }
                let bytes = &doc.bytes[(st + ts) as usize..(st + te) as usize];
                let id = s.intern.get(hash_bytes(sd, bytes), side, st + ts, te - ts, bufs);
                s.sim.push(id);
            }
            s.sim[from..].sort_unstable();
            s.sim_off.push(s.sim.len() as u32);
        }
    }
    let ids = |s: &PairScratch, k: usize| -> (usize, usize) { (s.sim_off[k] as usize, s.sim_off[k + 1] as usize) };
    if oc <= DP_MAX && nc <= DP_MAX {
        let w = nc + 1;
        s.dp.clear();
        s.dp.resize((oc + 1) * w, 0);
        s.sc.clear();
        s.sc.resize((oc + 1) * w, 0);
        for i in 1..=oc {
            for j in 1..=nc {
                let (a0, a1) = ids(s, i - 1);
                let (b0, b1) = ids(s, oc + j - 1);
                let sc = score(&s.sim[a0..a1], &s.sim[b0..b1]);
                s.sc[i * w + j] = sc;
                let mut best = s.dp[(i - 1) * w + j];
                if s.dp[i * w + j - 1] > best {
                    best = s.dp[i * w + j - 1];
                }
                if sc >= PAIR_MIN && s.dp[(i - 1) * w + j - 1] + sc > best {
                    best = s.dp[(i - 1) * w + j - 1] + sc;
                }
                s.dp[i * w + j] = best;
            }
        }
        let (mut i, mut j) = (oc, nc);
        while i > 0 && j > 0 {
            let sc = s.sc[i * w + j];
            if sc >= PAIR_MIN && s.dp[i * w + j] == s.dp[(i - 1) * w + j - 1] + sc {
                out.push((os + i - 1, ns + j - 1));
                i -= 1;
                j -= 1;
            } else if s.dp[i * w + j] == s.dp[(i - 1) * w + j] {
                i -= 1;
            } else {
                j -= 1;
            }
        }
        out.reverse();
    } else {
        let mut last: isize = -1;
        for i in 0..oc {
            let c = ((i * nc) / oc) as isize;
            let lo = (last + 1).max(c - BAND).max(0);
            let hi = (c + BAND).min(nc as isize - 1);
            let mut best = -1;
            let mut bj: isize = -1;
            let (a0, a1) = ids(s, i);
            let mut j = lo;
            while j <= hi {
                let (b0, b1) = ids(s, oc + j as usize);
                let sc = score(&s.sim[a0..a1], &s.sim[b0..b1]);
                if sc >= PAIR_MIN && sc > best {
                    best = sc;
                    bj = j;
                }
                j += 1;
            }
            if bj >= 0 {
                out.push((os + i, ns + bj as usize));
                last = bj;
            }
        }
    }
}

#[inline]
fn is_cont(c: Option<&u8>) -> bool {
    matches!(c, Some(&b) if (0x80..0xc0).contains(&b))
}

fn merge_noise(r: &mut Vec<(u32, u32)>) {
    if r.len() <= 1 {
        return;
    }
    let mut w = 0;
    for k in 1..r.len() {
        let (s, e) = r[k];
        if s - r[w].1 < NOISE {
            if e > r[w].1 {
                r[w].1 = e;
            }
        } else {
            w += 1;
            r[w] = (s, e);
        }
    }
    r.truncate(w + 1);
}

/// Changed byte ranges (relative to each line) of a paired old/new line.
pub fn word_ranges(la: &[u8], lb: &[u8], max_cost: usize, s: &mut PairScratch, ro: &mut Vec<(u32, u32)>, rn: &mut Vec<(u32, u32)>) {
    ro.clear();
    rn.clear();
    if la == lb {
        return;
    }
    tokenize(la, &mut s.toks);
    tokenize(lb, &mut s.toks_b);
    let (na, nb) = (s.toks.len(), s.toks_b.len());
    if na == 0 || nb == 0 {
        if na > 0 {
            ro.push((0, la.len() as u32));
        }
        if nb > 0 {
            rn.push((0, lb.len() as u32));
        }
        return;
    }
    let sd = seed();
    s.intern.reset(na + nb);
    let bufs = [la, lb];
    s.ta.clear();
    s.tb.clear();
    for &(ts, te, _) in &s.toks {
        s.ta.push(s.intern.get(hash_bytes(sd, &la[ts as usize..te as usize]), 0, ts, te - ts, bufs));
    }
    for &(ts, te, _) in &s.toks_b {
        s.tb.push(s.intern.get(hash_bytes(sd, &lb[ts as usize..te as usize]), 1, ts, te - ts, bufs));
    }
    s.chg_a.clear();
    s.chg_a.resize(na, 1);
    s.chg_b.clear();
    s.chg_b.resize(nb, 1);
    {
        let (ca, cb) = (&mut s.chg_a, &mut s.chg_b);
        myers(&s.ta, &s.tb, (max_cost / 2).max(1), &mut s.myers, &mut |i, j| {
            ca[i] = 0;
            cb[j] = 0;
        });
    }
    let (mut i, mut j) = (0usize, 0usize);
    while i < na || j < nb {
        let xa = i < na && s.chg_a[i] != 0;
        let xb = j < nb && s.chg_b[j] != 0;
        if !(xa || xb) {
            i += 1;
            j += 1;
            continue;
        }
        let (si, sj) = (i, j);
        while i < na && s.chg_a[i] != 0 {
            i += 1;
        }
        while j < nb && s.chg_b[j] != 0 {
            j += 1;
        }
        let (ca, cb) = (i - si, j - sj);
        if ca == 1 && cb == 1 {
            let (as_, ae) = (s.toks[si].0 as usize, s.toks[si].1 as usize);
            let (bs, be) = (s.toks_b[sj].0 as usize, s.toks_b[sj].1 as usize);
            let lim = (ae - as_).min(be - bs);
            let mut p = 0;
            while p < lim && la[as_ + p] == lb[bs + p] {
                p += 1;
            }
            while p > 0 && (is_cont(la.get(as_ + p)) || is_cont(lb.get(bs + p))) {
                p -= 1;
            }
            let mut q = 0;
            while q < lim - p && la[ae - 1 - q] == lb[be - 1 - q] {
                q += 1;
            }
            while q > 0 && (is_cont(la.get(ae - q)) || is_cont(lb.get(be - q))) {
                q -= 1;
            }
            if as_ + p < ae - q {
                ro.push(((as_ + p) as u32, (ae - q) as u32));
            }
            if bs + p < be - q {
                rn.push(((bs + p) as u32, (be - q) as u32));
            }
        } else {
            if ca > 0 {
                ro.push((s.toks[si].0, s.toks[i - 1].1));
            }
            if cb > 0 {
                rn.push((s.toks_b[sj].0, s.toks_b[j - 1].1));
            }
        }
    }
    merge_noise(ro);
    merge_noise(rn);
}

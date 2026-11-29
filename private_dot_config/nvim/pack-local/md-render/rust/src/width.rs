//! Display width per grapheme cluster, exactly like Neovim draws it.
//! Twin of lua/md_render/width.lua — keep both in sync.
use crate::width_table::TABLE;

const EXTEND: u8 = 1;
const EXTPICT: u8 = 2;
const PREPEND: u8 = 4;
const VS16UP: u8 = 8;

/// (width, class) of a codepoint.
pub fn lookup(cp: u32) -> (u32, u8) {
    if cp < 0x20 {
        return (if cp == 9 { 1 } else { 2 }, 0);
    }
    let (mut lo, mut hi) = (0usize, TABLE.len());
    while lo < hi {
        let mid = (lo + hi) / 2;
        let (s, e, w, c) = TABLE[mid];
        if cp < s {
            hi = mid;
        } else if cp > e {
            lo = mid + 1;
        } else {
            return (w as u32, c);
        }
    }
    (1, 0)
}

fn hangul(cp: u32) -> u8 {
    if (0x1100..=0x115F).contains(&cp) || (0xA960..=0xA97C).contains(&cp) {
        1
    } else if (0x1160..=0x11A7).contains(&cp) || (0xD7B0..=0xD7C6).contains(&cp) {
        2
    } else if (0x11A8..=0x11FF).contains(&cp) || (0xD7CB..=0xD7FB).contains(&cp) {
        3
    } else if (0xAC00..=0xD7A3).contains(&cp) {
        if (cp - 0xAC00) % 28 == 0 {
            4
        } else {
            5
        }
    } else {
        0
    }
}

fn is_control(cp: u32) -> bool {
    cp < 0x20 || (0x7F..=0x9F).contains(&cp)
}

/// Decode one UTF-8 codepoint at `i`. Returns (cp or None for invalid byte, length).
pub fn decode(s: &[u8], i: usize) -> (Option<u32>, usize) {
    let b = s[i];
    if b < 0x80 {
        return (Some(b as u32), 1);
    }
    let (need, mut cp, lo, hi): (usize, u32, u8, u8) = match b {
        0xC2..=0xDF => (1, (b - 0xC0) as u32, 0x80, 0xBF),
        0xE0..=0xEF => (
            2,
            (b - 0xE0) as u32,
            if b == 0xE0 { 0xA0 } else { 0x80 },
            if b == 0xED { 0x9F } else { 0xBF },
        ),
        0xF0..=0xF4 => (
            3,
            (b - 0xF0) as u32,
            if b == 0xF0 { 0x90 } else { 0x80 },
            if b == 0xF4 { 0x8F } else { 0xBF },
        ),
        _ => return (None, 1),
    };
    if i + need >= s.len() {
        return (None, 1);
    }
    for k in 1..=need {
        let c = s[i + k];
        let (l, h) = if k == 1 { (lo, hi) } else { (0x80, 0xBF) };
        if c < l || c > h {
            return (None, 1);
        }
        cp = cp * 64 + (c - 0x80) as u32;
    }
    (Some(cp), need + 1)
}

/// Display width of a byte string.
pub fn width(s: &[u8]) -> u32 {
    let mut total: u32 = 0;
    let mut cw: u32 = 0;
    let mut have = false;
    let mut first_vs16 = false;
    let mut ri_run: u32 = 0;
    let mut prev_ri = false;
    let mut pict: u8 = 0;
    let mut prev_prepend = false;
    let mut prev_control = false;
    let mut prev_h: u8 = 0;
    let mut ncp: u32 = 0;
    let mut p = 0usize;
    while p < s.len() {
        let (cp, len) = decode(s, p);
        match cp {
            None => {
                total += cw;
                cw = 4;
                have = true;
                ncp = 1;
                first_vs16 = false;
                ri_run = 0;
                prev_ri = false;
                pict = 0;
                prev_prepend = false;
                prev_control = true;
                prev_h = 0;
            }
            Some(cp) => {
                let (w, c) = lookup(cp);
                let h = hangul(cp);
                let ri = (0x1F1E6..=0x1F1FF).contains(&cp);
                let ctrl = is_control(cp);
                let mut join = false;
                if have && cp >= 0x80 && !ctrl && !prev_control {
                    if c & EXTEND != 0 {
                        join = true;
                    } else if prev_prepend {
                        join = true;
                    } else if c & EXTPICT != 0 && pict == 2 {
                        join = true;
                    } else if ri && prev_ri && ri_run % 2 == 1 {
                        join = true;
                    } else if h != 0 && prev_h != 0 {
                        join = match prev_h {
                            1 => h == 1 || h == 2 || h == 4 || h == 5,
                            2 | 4 => h == 2 || h == 3,
                            _ => h == 3,
                        };
                    }
                }
                if join {
                    if cp == 0xFE0F && ncp == 1 && first_vs16 {
                        cw = 2;
                    }
                    ncp += 1;
                } else {
                    ncp = 1;
                    total += cw;
                    cw = w;
                    have = true;
                    first_vs16 = c & VS16UP != 0;
                    ri_run = 0;
                    pict = 0;
                }
                if ri {
                    ri_run += 1;
                }
                prev_ri = ri;
                if c & EXTPICT != 0 {
                    pict = 1;
                } else if cp == 0x200D {
                    pict = if pict == 1 { 2 } else { 0 };
                } else if c & EXTEND != 0 {
                    if pict != 1 {
                        pict = 0;
                    }
                } else {
                    pict = 0;
                }
                prev_prepend = c & PREPEND != 0;
                prev_control = ctrl;
                prev_h = h;
            }
        }
        p += len;
    }
    total + cw
}

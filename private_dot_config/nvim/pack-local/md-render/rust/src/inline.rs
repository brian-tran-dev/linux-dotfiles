//! Inline markdown conceal analysis. Twin of lua/md_render/inline.lua.
//! All indices here are 0-based byte offsets.
use crate::width::width;

#[inline]
fn at(s: &[u8], i: isize) -> Option<u8> {
    if i < 0 {
        None
    } else {
        s.get(i as usize).copied()
    }
}

fn is_punct(b: Option<u8>) -> bool {
    matches!(b, Some(b) if (33..=47).contains(&b) || (58..=64).contains(&b) || (91..=96).contains(&b) || (123..=126).contains(&b))
}

fn is_space(b: Option<u8>) -> bool {
    matches!(b, None | Some(32) | Some(9) | Some(10) | Some(11) | Some(12) | Some(13))
}

fn is_alpha(b: Option<u8>) -> bool {
    matches!(b, Some(b) if b.is_ascii_alphabetic())
}

fn entity(name: &[u8]) -> Option<u8> {
    match name {
        b"&nbsp;" | b"&ensp;" | b"&emsp;" => Some(b' '),
        b"&lt;" => Some(b'<'),
        b"&gt;" => Some(b'>'),
        b"&amp;" => Some(b'&'),
        b"&quot;" => Some(b'"'),
        _ => None,
    }
}

/// Autolink starting at i ('<'); returns index of '>' or None.
fn autolink(s: &[u8], i: usize) -> Option<usize> {
    let n = s.len();
    let j = i + 1;
    if is_alpha(s.get(j).copied()) {
        let mut k = j + 1;
        while k < n {
            let b = s[k];
            if b.is_ascii_alphanumeric() || b == b'+' || b == b'.' || b == b'-' {
                k += 1;
            } else {
                break;
            }
        }
        let slen = k - j;
        if (2..=32).contains(&slen) && s.get(k) == Some(&b':') {
            k += 1;
            while k < n {
                let b = s[k];
                if b == b'>' {
                    return Some(k);
                } else if b <= 32 || b == b'<' {
                    break;
                }
                k += 1;
            }
        }
    }
    let mut k = i + 1;
    let mut saw_local = false;
    while k < n {
        let b = s[k];
        if b.is_ascii_alphanumeric() || b".!#$%&'*+/=?^_`{|}~-".contains(&b) {
            saw_local = true;
            k += 1;
        } else {
            break;
        }
    }
    if !saw_local || s.get(k) != Some(&b'@') {
        return None;
    }
    k += 1;
    let mut saw_domain = false;
    while k < n {
        let b = s[k];
        if b.is_ascii_alphanumeric() || b == b'-' || b == b'.' {
            saw_domain = true;
            k += 1;
        } else if b == b'>' && saw_domain {
            return Some(k);
        } else {
            return None;
        }
    }
    None
}

/// Parse "(dest "title")" at p ('('). Returns (index of ')', dest start, dest end exclusive).
fn inline_link(s: &[u8], p: usize) -> Option<(usize, usize, usize)> {
    let n = s.len();
    if s.get(p) != Some(&b'(') {
        return None;
    }
    let mut q = p + 1;
    while q < n && (s[q] == b' ' || s[q] == b'\t') {
        q += 1;
    }
    let (ds, de);
    if s.get(q) == Some(&b'<') {
        let mut k = q + 1;
        loop {
            match s.get(k).copied() {
                None | Some(b'<') | Some(b'\n') => return None,
                Some(b'\\') if is_punct(s.get(k + 1).copied()) => k += 2,
                Some(b'>') => break,
                _ => k += 1,
            }
        }
        ds = q;
        de = k + 1;
        q = k + 1;
    } else {
        let mut depth = 0u32;
        let mut k = q;
        while k < n {
            let b = s[k];
            if b == b'\\' && is_punct(s.get(k + 1).copied()) {
                k += 2;
            } else if b == b'(' {
                depth += 1;
                if depth > 32 {
                    return None;
                }
                k += 1;
            } else if b == b')' {
                if depth == 0 {
                    break;
                }
                depth -= 1;
                k += 1;
            } else if b <= 32 {
                break;
            } else {
                k += 1;
            }
        }
        if depth != 0 {
            return None;
        }
        ds = q;
        de = k.min(n);
        q = k;
    }
    let ws = q;
    while q < n && (s[q] == b' ' || s[q] == b'\t') {
        q += 1;
    }
    let b = s.get(q).copied();
    if q > ws && matches!(b, Some(b'"') | Some(b'\'') | Some(b'(')) {
        let open = b.unwrap_or(0);
        let closer = if open == b'(' { b')' } else { open };
        let mut k = q + 1;
        loop {
            match s.get(k).copied() {
                None => return None,
                Some(b'\\') if is_punct(s.get(k + 1).copied()) => k += 2,
                Some(c) if c == closer => break,
                Some(b'(') if open == b'(' => return None,
                _ => k += 1,
            }
        }
        q = k + 1;
        while q < n && (s[q] == b' ' || s[q] == b'\t') {
            q += 1;
        }
    }
    if s.get(q) != Some(&b')') {
        return None;
    }
    Some((q, ds, de))
}

struct Delim {
    ch: u8,
    pos: usize,
    len: usize,
    orig: usize,
    open: bool,
    close: bool,
}

struct Bracket {
    pos: usize,
    image: bool,
    active: bool,
    bottom: usize,
}

/// Result of analysis: hidden bytes, entity replacements, links (pos, type).
pub struct Analysis {
    pub hide: Vec<bool>,
    pub repl: Vec<u8>,
    pub links: Vec<(usize, u8)>,
}

fn ch_index(ch: u8) -> usize {
    match ch {
        b'*' => 0,
        b'_' => 1,
        _ => 2,
    }
}

fn process_emphasis(delims: &mut Vec<Delim>, hide: &mut [bool], bottom: usize) {
    let mut openers_bottom: [Option<usize>; 18] = [None; 18];
    let mut cur = bottom;
    while cur < delims.len() {
        if delims[cur].len > 0 && delims[cur].close {
            let key = ch_index(delims[cur].ch) * 6 + (delims[cur].orig % 3) * 2 + usize::from(delims[cur].open);
            let lb = bottom.max(openers_bottom[key].unwrap_or(bottom));
            let mut found = None;
            let mut k = cur;
            while k > lb {
                k -= 1;
                let o = &delims[k];
                if o.ch == delims[cur].ch && o.open && o.len > 0 {
                    found = Some(k);
                    break;
                }
            }
            if let Some(f) = found {
                let use_n = if delims[f].len >= 2 && delims[cur].len >= 2 { 2 } else { 1 };
                let o_end = delims[f].pos + delims[f].len;
                for b in (o_end - use_n)..o_end {
                    if let Some(h) = hide.get_mut(b) {
                        *h = true;
                    }
                }
                let dpos = delims[cur].pos;
                for b in dpos..dpos + use_n {
                    if let Some(h) = hide.get_mut(b) {
                        *h = true;
                    }
                }
                delims[f].len -= use_n;
                delims[cur].len -= use_n;
                delims[cur].pos += use_n;
                for m in (f + 1)..cur {
                    delims[m].len = 0;
                }
                if delims[cur].len == 0 {
                    cur += 1;
                }
            } else {
                openers_bottom[key] = Some(cur);
                if !delims[cur].open {
                    delims[cur].len = 0;
                }
                cur += 1;
            }
        } else {
            cur += 1;
        }
    }
    delims.truncate(bottom);
}

pub fn analyze(s: &[u8]) -> Analysis {
    let n = s.len();
    let mut hide = vec![false; n];
    let mut repl = vec![0u8; n];
    let mut delims: Vec<Delim> = Vec::new();
    let mut brackets: Vec<Bracket> = Vec::new();
    let mut links: Vec<(usize, u8)> = Vec::new();

    fn hide_range(hide: &mut [bool], a: usize, b_incl: usize) {
        let mut k = a;
        while k <= b_incl && k < hide.len() {
            hide[k] = true;
            k += 1;
        }
    }

    fn link_found(
        brackets: &mut Vec<Bracket>,
        delims: &mut Vec<Delim>,
        hide: &mut [bool],
        links: &mut Vec<(usize, u8)>,
        typ: u8,
    ) {
        let (pos, image, bottom) = match brackets.last() {
            Some(o) => (o.pos, o.image, o.bottom),
            None => return,
        };
        links.push((pos, typ));
        if let Some(h) = hide.get_mut(pos) {
            *h = true;
        }
        if image {
            if let Some(h) = hide.get_mut(pos + 1) {
                *h = true;
            }
        }
        process_emphasis(delims, hide, bottom);
        brackets.pop();
        if !image {
            for br in brackets.iter_mut() {
                if !br.image {
                    br.active = false;
                }
            }
        }
    }

    let mut i = 0usize;
    while i < n {
        let b = s[i];
        if b == b'\\' && is_punct(s.get(i + 1).copied()) {
            i += 2;
        } else if b == b'`' {
            let mut r = 1;
            while s.get(i + r) == Some(&b'`') {
                r += 1;
            }
            let mut k = i + r;
            let mut found = None;
            while k < n {
                if s[k] == b'`' {
                    let mut rr = 1;
                    while s.get(k + rr) == Some(&b'`') {
                        rr += 1;
                    }
                    if rr == r {
                        found = Some(k);
                        break;
                    }
                    k += rr;
                } else {
                    k += 1;
                }
            }
            if let Some(f) = found {
                hide_range(&mut hide, i, i + r - 1);
                hide_range(&mut hide, f, f + r - 1);
                i = f + r;
            } else {
                i += r;
            }
        } else if b == b'&' {
            // ^&[%w#]+;
            let mut k = i + 1;
            while k < n && (s[k].is_ascii_alphanumeric() || s[k] == b'#') {
                k += 1;
            }
            if k > i + 1 && s.get(k) == Some(&b';') {
                let m = &s[i..=k];
                if let Some(rep) = entity(m) {
                    repl[i] = rep;
                    hide_range(&mut hide, i + 1, k);
                }
                i = k + 1;
            } else {
                i += 1;
            }
        } else if b == b'<' {
            i = match autolink(s, i) {
                Some(e) => e + 1,
                None => i + 1,
            };
        } else if b == b'*' || b == b'_' || b == b'~' {
            let mut r = 1;
            while s.get(i + r) == Some(&b) {
                r += 1;
            }
            let prev = at(s, i as isize - 1);
            let nxt = s.get(i + r).copied();
            let left = !is_space(nxt) && (!is_punct(nxt) || is_space(prev) || is_punct(prev));
            let right = !is_space(prev) && (!is_punct(prev) || is_space(nxt) || is_punct(nxt));
            let (open, close) = if b == b'_' {
                (left && (!right || is_punct(prev)), right && (!left || is_punct(nxt)))
            } else {
                (left, right)
            };
            delims.push(Delim { ch: b, pos: i, len: r, orig: r, open, close });
            i += r;
        } else if b == b'!' && s.get(i + 1) == Some(&b'[') {
            brackets.push(Bracket { pos: i, image: true, active: true, bottom: delims.len() });
            i += 2;
        } else if b == b'[' {
            brackets.push(Bracket { pos: i, image: false, active: true, bottom: delims.len() });
            i += 1;
        } else if b == b']' {
            let (opos, oimage, oactive) = match brackets.last() {
                Some(o) => (o.pos, o.image, o.active),
                None => {
                    i += 1;
                    continue;
                }
            };
            if !oactive {
                brackets.pop();
                i += 1;
                continue;
            }
            if let Some((q, ds, de)) = inline_link(s, i + 1) {
                hide[i] = true;
                if let Some(h) = hide.get_mut(i + 1) {
                    *h = true;
                }
                for k in ds..de {
                    if let Some(h) = hide.get_mut(k) {
                        *h = true;
                    }
                }
                if let Some(h) = hide.get_mut(q) {
                    *h = true;
                }
                link_found(&mut brackets, &mut delims, &mut hide, &mut links, if oimage { 2 } else { 1 });
                i = q + 1;
            } else if s.get(i + 1) == Some(&b'[') {
                let mut k = i + 2;
                let mut ok = false;
                while k < n {
                    let c = s[k];
                    if c == b'\\' && is_punct(s.get(k + 1).copied()) {
                        k += 2;
                    } else if c == b'[' {
                        break;
                    } else if c == b']' {
                        ok = true;
                        break;
                    } else {
                        k += 1;
                    }
                }
                let label_ok = ok && {
                    let label = &s[i + 2..k];
                    label.is_empty() || label.iter().any(|&c| !matches!(c, b' ' | b'\t' | b'\n' | b'\r' | 11 | 12))
                };
                if label_ok {
                    hide_range(&mut hide, i, k);
                    link_found(&mut brackets, &mut delims, &mut hide, &mut links, if oimage { 2 } else { 1 });
                    i = k + 1;
                } else {
                    hide[i] = true;
                    link_found(&mut brackets, &mut delims, &mut hide, &mut links, 3);
                    i += 1;
                }
            } else if i > opos + if oimage { 2 } else { 1 } {
                hide[i] = true;
                link_found(&mut brackets, &mut delims, &mut hide, &mut links, 3);
                i += 1;
            } else {
                brackets.pop();
                i += 1;
            }
        } else {
            i += 1;
        }
    }
    process_emphasis(&mut delims, &mut hide, 0);
    links.sort_by_key(|l| l.0);
    Analysis { hide, repl, links }
}

/// Visible bytes for a conceal mode (0 raw, 1 one space per hidden run, 2 hidden).
pub fn visible(s: &[u8], mode: i32, a: &Analysis) -> Vec<u8> {
    if mode == 0 {
        return s.to_vec();
    }
    let mut out = Vec::with_capacity(s.len());
    let mut run = false;
    for k in 0..s.len() {
        if a.repl[k] != 0 {
            out.push(a.repl[k]);
            run = false;
        } else if a.hide[k] {
            if mode == 1 && !run {
                out.push(b' ');
            }
            run = true;
        } else {
            out.push(s[k]);
            run = false;
        }
    }
    out
}

/// Concealed display width of an inline string.
pub fn conceal_width(s: &[u8], mode: i32) -> u32 {
    if mode == 0 {
        return width(s);
    }
    let a = analyze(s);
    width(&visible(s, mode, &a))
}

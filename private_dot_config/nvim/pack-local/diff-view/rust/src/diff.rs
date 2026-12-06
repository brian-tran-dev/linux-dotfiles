//! Line diff of two documents: trim, intern, filter, histogram (git's algorithm, with
//! an explicit work stack), Myers fallback for ranges without a usable anchor, then
//! xdiff-style group compaction with git's indent heuristic.

use crate::doc::Doc;
use crate::intern::{Intern, EMPTY};
use crate::myers::{myers, MyersScratch};

const MAX_CHAIN: u32 = 64;

#[derive(Default)]
pub struct DiffScratch {
    pub intern: Intern,
    ids_a: Vec<u32>,
    ids_b: Vec<u32>,
    in_a: Vec<u8>,
    in_b: Vec<u8>,
    fa: Vec<u32>,
    fa_idx: Vec<u32>,
    fb: Vec<u32>,
    fb_idx: Vec<u32>,
    head: Vec<u32>,
    cnt: Vec<u32>,
    next: Vec<u32>,
    stack: Vec<(u32, u32, u32, u32)>,
    matches: Vec<(u32, u32)>,
    pub myers: MyersScratch,
    pub chg_a: Vec<u8>,
    pub chg_b: Vec<u8>,
    indent_a: Vec<i32>,
    indent_b: Vec<i32>,
}

/// A changed block, 0-based starts.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Hunk {
    pub os: usize,
    pub oc: usize,
    pub ns: usize,
    pub nc: usize,
}

impl DiffScratch {
    pub fn shrink(&mut self, used: usize) {
        self.intern.shrink(used);
        self.myers.shrink(used);
        let cap = used.max(256) * 4;
        for v in [&mut self.ids_a, &mut self.ids_b, &mut self.fa, &mut self.fa_idx, &mut self.fb, &mut self.fb_idx, &mut self.head, &mut self.cnt, &mut self.next] {
            if v.capacity() > cap {
                *v = Vec::new();
            }
        }
        for v in [&mut self.in_a, &mut self.in_b, &mut self.chg_a, &mut self.chg_b] {
            if v.capacity() > cap {
                *v = Vec::new();
            }
        }
        for v in [&mut self.indent_a, &mut self.indent_b] {
            if v.capacity() > cap {
                *v = Vec::new();
            }
        }
        if self.matches.capacity() > cap {
            self.matches = Vec::new();
        }
    }
}

/// Histogram diff of id sequences; matched pairs go to `matches`.
#[allow(clippy::too_many_arguments)]
fn histogram(
    a: &[u32],
    b: &[u32],
    head: &mut [u32],
    cnt: &mut [u32],
    next: &mut Vec<u32>,
    stack: &mut Vec<(u32, u32, u32, u32)>,
    ms: &mut MyersScratch,
    d_cap: usize,
    matches: &mut Vec<(u32, u32)>,
) {
    next.clear();
    next.resize(a.len(), EMPTY);
    stack.clear();
    stack.push((0, a.len() as u32, 0, b.len() as u32));
    while let Some((a0, a1, b0, b1)) = stack.pop() {
        let (mut a0, mut a1, mut b0, mut b1) = (a0 as usize, a1 as usize, b0 as usize, b1 as usize);
        while a0 < a1 && b0 < b1 && a[a0] == b[b0] {
            matches.push((a0 as u32, b0 as u32));
            a0 += 1;
            b0 += 1;
        }
        while a0 < a1 && b0 < b1 && a[a1 - 1] == b[b1 - 1] {
            a1 -= 1;
            b1 -= 1;
            matches.push((a1 as u32, b1 as u32));
        }
        if a0 == a1 || b0 == b1 {
            continue;
        }
        for i in (a0..a1).rev() {
            let id = a[i] as usize;
            next[i] = head[id];
            head[id] = i as u32;
            cnt[id] += 1;
        }
        // best = (rarity, len, start_a, start_b)
        let mut best: Option<(u32, usize, usize, usize)> = None;
        let mut saw_common = false;
        let mut j = b0;
        while j < b1 {
            let id = b[j] as usize;
            let c = cnt[id];
            if c == 0 {
                j += 1;
                continue;
            }
            saw_common = true;
            if c > MAX_CHAIN {
                j += 1;
                continue;
            }
            let mut next_j = j + 1;
            let mut ai = head[id];
            while ai != EMPTY {
                let ai_u = ai as usize;
                let (mut sa, mut sb) = (ai_u, j);
                let mut rar = c;
                while sa > a0 && sb > b0 && a[sa - 1] == b[sb - 1] {
                    sa -= 1;
                    sb -= 1;
                    rar = rar.min(cnt[a[sa] as usize]);
                }
                let (mut ea, mut eb) = (ai_u + 1, j + 1);
                while ea < a1 && eb < b1 && a[ea] == b[eb] {
                    rar = rar.min(cnt[a[ea] as usize]);
                    ea += 1;
                    eb += 1;
                }
                let len = ea - sa;
                let better = match best {
                    None => true,
                    Some((br, bl, _, _)) => rar < br || (rar == br && len > bl),
                };
                if better {
                    best = Some((rar, len, sa, sb));
                }
                if eb > next_j {
                    next_j = eb;
                }
                ai = next[ai_u];
            }
            j = next_j;
        }
        for i in a0..a1 {
            let id = a[i] as usize;
            head[id] = EMPTY;
            cnt[id] = 0;
        }
        if let Some((_, len, sa, sb)) = best {
            for k in 0..len {
                matches.push(((sa + k) as u32, (sb + k) as u32));
            }
            stack.push((a0 as u32, sa as u32, b0 as u32, sb as u32));
            stack.push(((sa + len) as u32, a1 as u32, (sb + len) as u32, b1 as u32));
        } else if saw_common {
            let (oa, ob) = (a0, b0);
            myers(&a[a0..a1], &b[b0..b1], d_cap, ms, &mut |i, j| matches.push(((oa + i) as u32, (ob + j) as u32)));
        }
    }
}

// ---------------------------------------------------------------------------------
// Group compaction (port of xdiff's xdl_change_compact with the indent heuristic)
// ---------------------------------------------------------------------------------

const MAX_INDENT: i32 = 200;
const MAX_BLANKS: i32 = 20;
const START_OF_FILE_PENALTY: i32 = 1;
const END_OF_FILE_PENALTY: i32 = 21;
const TOTAL_BLANK_WEIGHT: i32 = -30;
const POST_BLANK_WEIGHT: i32 = 6;
const RELATIVE_INDENT_PENALTY: i32 = -4;
const RELATIVE_INDENT_WITH_BLANK_PENALTY: i32 = 10;
const RELATIVE_OUTDENT_PENALTY: i32 = 24;
const RELATIVE_OUTDENT_WITH_BLANK_PENALTY: i32 = 17;
const RELATIVE_DEDENT_PENALTY: i32 = 23;
const RELATIVE_DEDENT_WITH_BLANK_PENALTY: i32 = 17;
const INDENT_WEIGHT: i32 = 60;
const INDENT_HEURISTIC_MAX_SLIDING: isize = 100;
const UNKNOWN: i32 = i32::MIN;

fn get_indent(s: &[u8]) -> i32 {
    let mut ret = 0;
    for &c in s {
        let space = c == b' ' || c == b'\t' || c == b'\n' || c == 0x0b || c == 0x0c || c == b'\r';
        if !space {
            return ret;
        } else if c == b' ' {
            ret += 1;
        } else if c == b'\t' {
            ret += 8 - ret % 8;
        }
        if ret >= MAX_INDENT {
            return MAX_INDENT;
        }
    }
    -1
}

struct Lines<'a> {
    doc: &'a Doc,
    indent: &'a mut Vec<i32>,
}

impl Lines<'_> {
    fn indent(&mut self, i: usize) -> i32 {
        let v = self.indent[i];
        if v != UNKNOWN {
            return v;
        }
        let v = get_indent(self.doc.line(i));
        self.indent[i] = v;
        v
    }
}

#[derive(Default)]
struct Measure {
    end_of_file: bool,
    indent: i32,
    pre_blank: i32,
    pre_indent: i32,
    post_blank: i32,
    post_indent: i32,
}

fn measure_split(f: &mut Lines, split: isize) -> Measure {
    let n = f.doc.len() as isize;
    let mut m = Measure::default();
    if split >= n {
        m.end_of_file = true;
        m.indent = -1;
    } else {
        m.indent = f.indent(split as usize);
    }
    m.pre_indent = -1;
    let mut i = split - 1;
    while i >= 0 {
        m.pre_indent = f.indent(i as usize);
        if m.pre_indent != -1 {
            break;
        }
        m.pre_blank += 1;
        if m.pre_blank == MAX_BLANKS {
            m.pre_indent = 0;
            break;
        }
        i -= 1;
    }
    m.post_indent = -1;
    let mut i = split + 1;
    while i < n {
        m.post_indent = f.indent(i as usize);
        if m.post_indent != -1 {
            break;
        }
        m.post_blank += 1;
        if m.post_blank == MAX_BLANKS {
            m.post_indent = 0;
            break;
        }
        i += 1;
    }
    m
}

#[derive(Clone, Copy, Default)]
struct Score {
    effective_indent: i32,
    penalty: i32,
}

fn score_add_split(m: &Measure, s: &mut Score) {
    if m.pre_indent == -1 && m.pre_blank == 0 {
        s.penalty += START_OF_FILE_PENALTY;
    }
    if m.end_of_file {
        s.penalty += END_OF_FILE_PENALTY;
    }
    let post_blank = if m.indent == -1 { 1 + m.post_blank } else { 0 };
    let total_blank = m.pre_blank + post_blank;
    s.penalty += TOTAL_BLANK_WEIGHT * total_blank;
    s.penalty += POST_BLANK_WEIGHT * post_blank;
    let indent = if m.indent != -1 { m.indent } else { m.post_indent };
    let any_blanks = total_blank != 0;
    s.effective_indent += indent;
    if indent == -1 || m.pre_indent == -1 {
    } else if indent > m.pre_indent {
        s.penalty += if any_blanks { RELATIVE_INDENT_WITH_BLANK_PENALTY } else { RELATIVE_INDENT_PENALTY };
    } else if indent == m.pre_indent {
    } else if m.post_indent != -1 && m.post_indent > indent {
        s.penalty += if any_blanks { RELATIVE_OUTDENT_WITH_BLANK_PENALTY } else { RELATIVE_OUTDENT_PENALTY };
    } else {
        s.penalty += if any_blanks { RELATIVE_DEDENT_WITH_BLANK_PENALTY } else { RELATIVE_DEDENT_PENALTY };
    }
}

fn score_cmp(s1: &Score, s2: &Score) -> i32 {
    let cmp_indents = (s1.effective_indent > s2.effective_indent) as i32 - (s1.effective_indent < s2.effective_indent) as i32;
    INDENT_WEIGHT * cmp_indents + (s1.penalty - s2.penalty)
}

#[derive(Clone, Copy)]
struct Group {
    start: isize,
    end: isize,
}

#[inline]
fn rc(chg: &[u8], i: isize) -> bool {
    chg[(i + 1) as usize] != 0
}

fn group_init(chg: &[u8]) -> Group {
    let mut g = Group { start: 0, end: 0 };
    while rc(chg, g.end) {
        g.end += 1;
    }
    g
}

fn group_next(chg: &[u8], n: isize, g: &mut Group) -> bool {
    if g.end == n {
        return false;
    }
    g.start = g.end + 1;
    g.end = g.start;
    while rc(chg, g.end) {
        g.end += 1;
    }
    true
}

fn group_previous(chg: &[u8], g: &mut Group) -> bool {
    if g.start == 0 {
        return false;
    }
    g.end = g.start - 1;
    g.start = g.end;
    while rc(chg, g.start - 1) {
        g.start -= 1;
    }
    true
}

fn slide_down(doc: &Doc, chg: &mut [u8], g: &mut Group) -> bool {
    let n = doc.len() as isize;
    if g.end < n && doc.eq_lines(g.start as usize, g.end as usize) {
        chg[(g.start + 1) as usize] = 0;
        g.start += 1;
        chg[(g.end + 1) as usize] = 1;
        g.end += 1;
        while rc(chg, g.end) {
            g.end += 1;
        }
        true
    } else {
        false
    }
}

fn slide_up(doc: &Doc, chg: &mut [u8], g: &mut Group) -> bool {
    if g.start > 0 && doc.eq_lines((g.start - 1) as usize, (g.end - 1) as usize) {
        g.start -= 1;
        chg[(g.start + 1) as usize] = 1;
        g.end -= 1;
        chg[(g.end + 1) as usize] = 0;
        while rc(chg, g.start - 1) {
            g.start -= 1;
        }
        true
    } else {
        false
    }
}

fn compact(doc: &Doc, chg: &mut [u8], ochg: &[u8], on: usize, indent: &mut Vec<i32>) {
    let n = doc.len() as isize;
    let on = on as isize;
    let mut lines = Lines { doc, indent };
    let mut g = group_init(chg);
    let mut go = group_init(ochg);
    loop {
        if g.end != g.start {
            let mut earliest_end;
            let mut end_matching_other;
            loop {
                let groupsize = g.end - g.start;
                end_matching_other = -1;
                while slide_up(doc, chg, &mut g) {
                    if !group_previous(ochg, &mut go) {
                        return; // group sync broken: keep what we have
                    }
                }
                earliest_end = g.end;
                if go.end > go.start {
                    end_matching_other = g.end;
                }
                loop {
                    if !slide_down(doc, chg, &mut g) {
                        break;
                    }
                    if !group_next(ochg, on, &mut go) {
                        return;
                    }
                    if go.end > go.start {
                        end_matching_other = g.end;
                    }
                }
                if groupsize == g.end - g.start {
                    break;
                }
            }
            if g.end == earliest_end {
                // no shifting was possible
            } else if end_matching_other != -1 {
                while go.end == go.start {
                    if !slide_up(doc, chg, &mut g) || !group_previous(ochg, &mut go) {
                        return;
                    }
                }
            } else {
                let groupsize = g.end - g.start;
                let mut shift = earliest_end;
                if g.end - groupsize - 1 > shift {
                    shift = g.end - groupsize - 1;
                }
                if g.end - INDENT_HEURISTIC_MAX_SLIDING > shift {
                    shift = g.end - INDENT_HEURISTIC_MAX_SLIDING;
                }
                let mut best_shift = -1;
                let mut best = Score::default();
                while shift <= g.end {
                    let mut score = Score::default();
                    let m = measure_split(&mut lines, shift);
                    score_add_split(&m, &mut score);
                    let m = measure_split(&mut lines, shift - groupsize);
                    score_add_split(&m, &mut score);
                    if best_shift == -1 || score_cmp(&score, &best) <= 0 {
                        best = score;
                        best_shift = shift;
                    }
                    shift += 1;
                }
                while g.end > best_shift {
                    if !slide_up(doc, chg, &mut g) || !group_previous(ochg, &mut go) {
                        return;
                    }
                }
            }
        }
        if !group_next(chg, n, &mut g) {
            break;
        }
        if !group_next(ochg, on, &mut go) {
            break;
        }
    }
}

/// Line diff of a → b. Returns the changed blocks (0-based starts).
pub fn diff_docs(a: &Doc, b: &Doc, max_cost: usize, s: &mut DiffScratch, hunks: &mut Vec<Hunk>) {
    let n = a.len();
    let m = b.len();
    let d_cap = (max_cost / 2).max(1);
    // 1. trim
    let mut p = 0;
    while p < n && p < m && a.hashes[p] == b.hashes[p] && a.line(p) == b.line(p) {
        p += 1;
    }
    let mut q = 0;
    while q < n - p && q < m - p && a.hashes[n - 1 - q] == b.hashes[m - 1 - q] && a.line(n - 1 - q) == b.line(m - 1 - q) {
        q += 1;
    }
    let (ma, mb) = (n - p - q, m - p - q);
    s.chg_a.clear();
    s.chg_a.resize(n + 2, 0);
    s.chg_b.clear();
    s.chg_b.resize(m + 2, 0);
    for i in p..p + ma {
        s.chg_a[i + 1] = 1;
    }
    for j in p..p + mb {
        s.chg_b[j + 1] = 1;
    }
    if ma > 0 && mb > 0 {
        // 2. intern
        s.intern.reset(ma + mb);
        let bufs = [&a.bytes[..], &b.bytes[..]];
        s.ids_a.clear();
        s.ids_b.clear();
        for i in p..p + ma {
            let (st, ln) = a.span(i);
            s.ids_a.push(s.intern.get(a.hashes[i], 0, st, ln, bufs));
        }
        for j in p..p + mb {
            let (st, ln) = b.span(j);
            s.ids_b.push(s.intern.get(b.hashes[j], 1, st, ln, bufs));
        }
        let nids = s.intern.count as usize;
        // 3. filter
        s.in_a.clear();
        s.in_a.resize(nids, 0);
        s.in_b.clear();
        s.in_b.resize(nids, 0);
        for &id in &s.ids_a {
            s.in_a[id as usize] = 1;
        }
        for &id in &s.ids_b {
            s.in_b[id as usize] = 1;
        }
        s.fa.clear();
        s.fa_idx.clear();
        s.fb.clear();
        s.fb_idx.clear();
        for (k, &id) in s.ids_a.iter().enumerate() {
            if s.in_b[id as usize] != 0 {
                s.fa.push(id);
                s.fa_idx.push((p + k) as u32);
            }
        }
        for (k, &id) in s.ids_b.iter().enumerate() {
            if s.in_a[id as usize] != 0 {
                s.fb.push(id);
                s.fb_idx.push((p + k) as u32);
            }
        }
        // 4. histogram (+ Myers fallback)
        if !s.fa.is_empty() && !s.fb.is_empty() {
            s.head.clear();
            s.head.resize(nids, EMPTY);
            s.cnt.clear();
            s.cnt.resize(nids, 0);
            s.matches.clear();
            histogram(&s.fa, &s.fb, &mut s.head, &mut s.cnt, &mut s.next, &mut s.stack, &mut s.myers, d_cap, &mut s.matches);
            for &(i, j) in &s.matches {
                s.chg_a[s.fa_idx[i as usize] as usize + 1] = 0;
                s.chg_b[s.fb_idx[j as usize] as usize + 1] = 0;
            }
        }
    }
    // 5. compaction (both directions, like xdiff)
    if ma > 0 || mb > 0 {
        s.indent_a.clear();
        s.indent_a.resize(n, UNKNOWN);
        s.indent_b.clear();
        s.indent_b.resize(m, UNKNOWN);
        compact(a, &mut s.chg_a, &s.chg_b, m, &mut s.indent_a);
        compact(b, &mut s.chg_b, &s.chg_a, n, &mut s.indent_b);
    }
    // 6. blocks
    hunks.clear();
    let (mut i, mut j) = (0usize, 0usize);
    while i < n || j < m {
        let ca = i < n && s.chg_a[i + 1] != 0;
        let cb = j < m && s.chg_b[j + 1] != 0;
        if ca || cb {
            let (si, sj) = (i, j);
            while i < n && s.chg_a[i + 1] != 0 {
                i += 1;
            }
            while j < m && s.chg_b[j + 1] != 0 {
                j += 1;
            }
            hunks.push(Hunk { os: si, oc: i - si, ns: sj, nc: j - sj });
        } else {
            i += 1;
            j += 1;
        }
    }
}

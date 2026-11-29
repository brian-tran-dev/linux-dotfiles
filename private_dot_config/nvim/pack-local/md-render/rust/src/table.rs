//! Pipe-table splitting and measurement. Twin of lua/md_render/tablecore.lua.
use crate::inline::{analyze, visible};
use crate::width::width;

/// A cell: content [cs, ce) as 0-based byte offsets; `closed` when a pipe ends it.
pub struct Cell {
    pub cs: usize,
    pub ce: usize,
}

fn is_ws(b: u8) -> bool {
    matches!(b, b' ' | b'\t' | b'\n' | b'\r' | 11 | 12)
}

pub fn split(line: &[u8]) -> Option<Vec<Cell>> {
    let n = line.len();
    let mut pipes = Vec::new();
    for k in 0..n {
        if line[k] == b'|' && (k == 0 || line[k - 1] != b'\\') {
            pipes.push(k);
        }
    }
    if pipes.is_empty() {
        return None;
    }
    let fs = line.iter().position(|&b| !is_ws(b)).unwrap_or(n);
    let mut ls = n; // exclusive end after trimming spaces/tabs
    while ls > 0 && (line[ls - 1] == b' ' || line[ls - 1] == b'\t') {
        ls -= 1;
    }
    let mut cells = Vec::new();
    let mut start = 0usize;
    for (idx, &p) in pipes.iter().enumerate() {
        if !(idx == 0 && p == fs) {
            cells.push(Cell { cs: start, ce: p });
        }
        start = p + 1;
    }
    let last = *pipes.last().unwrap_or(&usize::MAX);
    if !(ls > 0 && last == ls - 1) {
        cells.push(Cell { cs: start, ce: n });
    }
    Some(cells)
}

fn trim(s: &[u8]) -> &[u8] {
    let a = s.iter().position(|&b| !is_ws(b)).unwrap_or(s.len());
    let b = s.iter().rposition(|&b| !is_ws(b)).map(|p| p + 1).unwrap_or(a);
    &s[a..b.max(a)]
}

/// Delimiter row? Returns (cells, aligns).
pub fn delimiter(line: &[u8]) -> Option<(Vec<Cell>, Vec<i32>)> {
    let cells = split(line)?;
    if cells.is_empty() {
        return None;
    }
    let mut aligns = Vec::with_capacity(cells.len());
    for c in &cells {
        let t = trim(&line[c.cs..c.ce.max(c.cs)]);
        // ^:?-+:?$
        let mut a = 0usize;
        let mut b = t.len();
        let l = t.first() == Some(&b':');
        if l {
            a = 1;
        }
        let r = b > a && t.last() == Some(&b':');
        if r {
            b -= 1;
        }
        if b <= a || !t[a..b].iter().all(|&x| x == b'-') {
            return None;
        }
        aligns.push(if l && r {
            2
        } else if r {
            3
        } else if l {
            1
        } else {
            0
        });
    }
    Some((cells, aligns))
}

/// Measure a table (rows = header, delimiter, body...). See tablecore.lua for the layout.
pub fn measure(rows: &[&[u8]], mode: i32, icon_w: i32) -> Vec<i32> {
    let mut out = Vec::new();
    let aligns = rows.get(1).and_then(|r| delimiter(r)).map(|(_, a)| a).unwrap_or_default();
    for (r, line) in rows.iter().enumerate() {
        let kind = if r == 0 { 0 } else if r == 1 { 1 } else { 2 };
        let cells = split(line).unwrap_or_default();
        for (ci, c) in cells.iter().enumerate() {
            let text: &[u8] = if c.ce > c.cs { &line[c.cs..c.ce] } else { &[] };
            let wr = width(text) as i32;
            let mut wc = wr;
            let mut dash = -1i32;
            let mut icons: Vec<(usize, u8)> = Vec::new();
            if kind == 1 {
                if let Some(last) = text.iter().rposition(|&b| b == b'-') {
                    dash = (c.cs + last + 1) as i32;
                }
            } else if !text.is_empty() {
                let a = analyze(text);
                if mode != 0 {
                    wc = width(&visible(text, mode, &a)) as i32;
                }
                icons = a.links.iter().copied().filter(|l| l.1 != 3).collect();
            }
            wc += icon_w * icons.len() as i32;
            out.push(r as i32);
            out.push(c.cs as i32);
            out.push(c.ce as i32);
            out.push(wc);
            out.push(wr);
            out.push(kind);
            out.push(if kind == 1 { *aligns.get(ci).unwrap_or(&0) } else { 0 });
            out.push(dash);
            out.push(icons.len() as i32);
            for (pos, typ) in icons {
                out.push((c.cs + pos) as i32);
                out.push(typ as i32);
            }
        }
    }
    out
}

/// Link/image icon positions of a whole line: flat (col, type).
pub fn links(line: &[u8]) -> Vec<i32> {
    let a = analyze(line);
    let mut out = Vec::new();
    for (pos, typ) in a.links {
        if typ != 3 {
            out.push(pos as i32);
            out.push(typ as i32);
        }
    }
    out
}

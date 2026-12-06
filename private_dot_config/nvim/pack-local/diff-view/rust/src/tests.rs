//! Crate-level tests: validity of every result, hand-written expected outputs, fuzzing
//! for panics, splice == reload through the full pipeline, branch index vs naive.

use crate::branch::BranchIndex;
use crate::doc::Doc;
use crate::testutil::Rng;
use crate::{compute, REC_HUNK, REC_NEW_RANGE, REC_OLD_RANGE, REC_PAIR};

fn doc(lines: &[&str]) -> Doc {
    let mut d = Doc::new();
    let mut s = String::new();
    for l in lines {
        s.push_str(l);
        s.push('\n');
    }
    d.set(s.as_bytes()).unwrap();
    d
}

#[derive(Debug, Default, PartialEq)]
struct Res {
    hunks: Vec<[i32; 4]>,
    pairs: Vec<(i32, i32)>,
    old_r: Vec<(i32, i32, i32)>,
    new_r: Vec<(i32, i32, i32)>,
}

fn run(a: &Doc, b: &Doc) -> Res {
    let mut out = Vec::new();
    compute(a, b, 4096, 1000, &mut out);
    let mut r = Res::default();
    for rec in out.chunks_exact(5) {
        match rec[0] {
            REC_HUNK => r.hunks.push([rec[1], rec[2], rec[3], rec[4]]),
            REC_PAIR => r.pairs.push((rec[1], rec[2])),
            REC_OLD_RANGE => r.old_r.push((rec[1], rec[2], rec[3])),
            REC_NEW_RANGE => r.new_r.push((rec[1], rec[2], rec[3])),
            t => panic!("bad record type {t}"),
        }
    }
    r
}

/// Checks that the hunks transform a into b, pairs lie inside hunks and are increasing,
/// and ranges lie inside their lines.
fn validate(a: &Doc, b: &Doc, r: &Res) {
    let (mut i, mut j) = (0usize, 0usize); // 0-based next unconsumed lines
    for h in &r.hunks {
        let (os, oc, ns, nc) = (h[0] as usize, h[1] as usize, h[2] as usize, h[3] as usize);
        let s0 = if oc > 0 { os - 1 } else { os };
        let t0 = if nc > 0 { ns - 1 } else { ns };
        assert!(s0 >= i && t0 >= j, "hunks out of order {:?}", r.hunks);
        assert_eq!(s0 - i, t0 - j, "unchanged run lengths differ {:?}", r.hunks);
        for k in 0..(s0 - i) {
            assert_eq!(a.line(i + k), b.line(j + k), "unchanged line differs");
        }
        i = s0 + oc;
        j = t0 + nc;
        assert!(oc + nc > 0, "empty hunk");
    }
    assert!(i <= a.len() && j <= b.len());
    assert_eq!(a.len() - i, b.len() - j, "tail lengths differ");
    for k in 0..(a.len() - i) {
        assert_eq!(a.line(i + k), b.line(j + k));
    }
    let mut last = (0, 0);
    for &(ol, nl) in &r.pairs {
        assert!(ol > last.0 && nl > last.1, "pairs not increasing");
        last = (ol, nl);
        let inside = r.hunks.iter().any(|h| h[1] > 0 && h[3] > 0 && ol >= h[0] && ol < h[0] + h[1] && nl >= h[2] && nl < h[2] + h[3]);
        assert!(inside, "pair outside hunks");
    }
    for &(l, s, e) in &r.old_r {
        assert!(s < e && (e as usize) <= a.line(l as usize - 1).len());
    }
    for &(l, s, e) in &r.new_r {
        assert!(s < e && (e as usize) <= b.line(l as usize - 1).len());
    }
}

#[test]
fn hand_written_cases() {
    // one-character edit
    let r = run(&doc(&["a", "local count1 = 1", "b"]), &doc(&["a", "local count2 = 1", "b"]));
    assert_eq!(r.hunks, vec![[2, 1, 2, 1]]);
    assert_eq!(r.pairs, vec![(2, 2)]);
    assert_eq!(r.old_r, vec![(2, 11, 12)]);
    assert_eq!(r.new_r, vec![(2, 11, 12)]);

    // pure insert / delete / empty documents
    assert_eq!(run(&doc(&[]), &doc(&["a"])).hunks, vec![[0, 0, 1, 1]]);
    assert_eq!(run(&doc(&["a"]), &doc(&[])).hunks, vec![[1, 1, 0, 0]]);
    assert_eq!(run(&doc(&[]), &doc(&[])).hunks, Vec::<[i32; 4]>::new());
    assert_eq!(run(&doc(&["x", "y"]), &doc(&["x", "z", "y"])).hunks, vec![[1, 0, 2, 1]]);

    // blank-line boundary: the inserted function is placed between the blank lines
    let old = doc(&["fn a() {", "    x", "}", "", "fn c() {", "    z", "}"]);
    let new = doc(&["fn a() {", "    x", "}", "", "fn b() {", "    y", "}", "", "fn c() {", "    z", "}"]);
    assert_eq!(run(&old, &new).hunks, vec![[4, 0, 5, 4]]);

    // indent heuristic: inserted block inside a nested structure
    let old = doc(&["if a then", "  one()", "end", "if b then", "  two()", "end"]);
    let new = doc(&["if a then", "  one()", "end", "if c then", "  three()", "end", "if b then", "  two()", "end"]);
    assert_eq!(run(&old, &new).hunks, vec![[3, 0, 4, 3]]);

    // renamed identifier
    let r = run(&doc(&["local foo = 1", "print(foo)"]), &doc(&["local bar = 1", "print(bar)"]));
    assert_eq!(r.hunks, vec![[1, 2, 1, 2]]);
    assert_eq!(r.pairs, vec![(1, 1), (2, 2)]);
    assert_eq!(r.old_r, vec![(1, 6, 9), (2, 6, 9)]);
    assert_eq!(r.new_r, vec![(1, 6, 9), (2, 6, 9)]);

    // unrelated lines are not paired
    let r = run(&doc(&["alpha beta gamma"]), &doc(&["1 + 2 == 3"]));
    assert_eq!(r.pairs, vec![]);

    // UTF-8: refine stops at character boundaries
    let r = run(&doc(&["x = héllo"]), &doc(&["x = hallo"]));
    assert_eq!(r.old_r, vec![(1, 5, 7)]);
    assert_eq!(r.new_r, vec![(1, 5, 6)]);
    let r = run(&doc(&["x = 日本語"]), &doc(&["x = 日本人"]));
    assert_eq!(r.old_r, vec![(1, 10, 13)]);
    assert_eq!(r.new_r, vec![(1, 10, 13)]);
    let r = run(&doc(&["x = aé"]), &doc(&["x = aè"]));
    assert_eq!(r.old_r, vec![(1, 5, 7)]);
    assert_eq!(r.new_r, vec![(1, 5, 7)]);

    // noise merge: ranges 2 bytes apart become one
    let r = run(&doc(&["f(a, b)"]), &doc(&["f(x, y)"]));
    assert_eq!(r.old_r, vec![(1, 2, 6)]);
    assert_eq!(r.new_r, vec![(1, 2, 6)]);

    // moved block stays a valid diff
    let a = doc(&["A", "B", "C", "D", "E", "F"]);
    let b = doc(&["A", "E", "F", "B", "C", "D"]);
    validate(&a, &b, &run(&a, &b));
}

fn random_doc(rng: &mut Rng, n: usize) -> Vec<String> {
    (0..n).map(|_| rng.word()).collect()
}

fn to_doc(v: &[String]) -> Doc {
    let r: Vec<&str> = v.iter().map(|s| s.as_str()).collect();
    doc(&r)
}

fn mutate(rng: &mut Rng, v: &[String]) -> Vec<String> {
    let mut out = v.to_vec();
    for _ in 0..rng.below(6) {
        let pos = rng.below(out.len() + 1);
        match rng.below(4) {
            0 => out.insert(pos, rng.word()),
            1 if pos < out.len() => {
                out.remove(pos);
            }
            2 if pos < out.len() => {
                let w = rng.word();
                out[pos].push_str(&w);
            }
            _ => {
                if pos < out.len() {
                    out[pos] = rng.word();
                }
            }
        }
    }
    out
}

#[test]
fn fuzz_no_panics_valid_results() {
    let mut rng = Rng(42);
    let rounds = 200_000;
    for _ in 0..rounds {
        let na = rng.below(25);
        let a = random_doc(&mut rng, na);
        let b = if rng.below(4) == 0 {
            let nb = rng.below(25);
            random_doc(&mut rng, nb)
        } else {
            mutate(&mut rng, &a)
        };
        let (da, db) = (to_doc(&a), to_doc(&b));
        let r = run(&da, &db);
        validate(&da, &db, &r);
    }
}

#[test]
fn fuzz_raw_bytes() {
    let mut rng = Rng(9);
    for _ in 0..20_000 {
        let mut ta: Vec<u8> = (0..rng.below(80)).map(|_| [b'a', b'\n', 0xc3, 0xa9, b' ', b'\t', b'(', 0xff, 0][rng.below(9)]).collect();
        let tb: Vec<u8> = (0..rng.below(80)).map(|_| [b'a', b'\n', 0xc3, 0xa9, b' ', b'\t', b'(', 0xff, 0][rng.below(9)]).collect();
        if rng.below(2) == 0 {
            ta = tb.clone();
            if !ta.is_empty() {
                let k = rng.below(ta.len());
                ta[k] = b'z';
            }
        }
        let (mut da, mut db) = (Doc::new(), Doc::new());
        da.set(&ta).unwrap();
        db.set(&tb).unwrap();
        let r = run(&da, &db);
        validate(&da, &db, &r);
    }
}

#[test]
fn incremental_equals_reload() {
    let mut rng = Rng(3);
    for _ in 0..2000 {
        let a = random_doc(&mut rng, 20);
        let mut v = a.clone();
        let da = to_doc(&a);
        let mut db = to_doc(&v);
        for _ in 0..5 {
            let first = rng.below(v.len() + 1);
            let old = rng.below(v.len() - first + 1).min(3);
            let na = rng.below(3);
            let add = random_doc(&mut rng, na);
            let mut text = String::new();
            for l in &add {
                text.push_str(l);
                text.push('\n');
            }
            db.splice(first, old, text.as_bytes()).unwrap();
            v.splice(first..first + old, add);
            let full = to_doc(&v);
            assert_eq!(run(&da, &db), run(&da, &full));
        }
    }
}

#[test]
fn large_blocks_use_banded_pairing() {
    let a: Vec<String> = (0..200).map(|i| format!("value_{i} = compute({i})")).collect();
    let b: Vec<String> = (0..200).map(|i| format!("value_{i} = compute({})", i + 1)).collect();
    let (da, db) = (to_doc(&a), to_doc(&b));
    let r = run(&da, &db);
    validate(&da, &db, &r);
    assert!(r.pairs.len() > 150, "pairs {}", r.pairs.len());
}

#[test]
fn many_repeats_fall_back_to_myers() {
    let a: Vec<String> = (0..500).map(|i| if i % 3 == 0 { "x".into() } else { "}".into() }).collect();
    let mut b = a.clone();
    b.insert(250, "new".into());
    b.remove(10);
    let (da, db) = (to_doc(&a), to_doc(&b));
    let r = run(&da, &db);
    validate(&da, &db, &r);
    let changed: i32 = r.hunks.iter().map(|h| h[1] + h[3]).sum();
    assert!(changed <= 4, "changed {changed}");
}

// ---------------------------------------------------------------------------------
// Branch index vs naive reachability
// ---------------------------------------------------------------------------------

fn oid(n: usize) -> String {
    format!("{:040x}", n + 1)
}

#[test]
fn branch_index_matches_naive() {
    let mut rng = Rng(77);
    for _ in 0..300 {
        let n = 2 + rng.below(60);
        // commit k has parents among 0..k
        let mut parents: Vec<Vec<usize>> = Vec::new();
        for k in 0..n {
            let mut p = Vec::new();
            if k > 0 {
                p.push(rng.below(k));
                if k > 2 && rng.below(4) == 0 {
                    let q = rng.below(k);
                    if q != p[0] {
                        p.push(q);
                    }
                }
            }
            parents.push(p);
        }
        let nb = 1 + rng.below(70);
        let tips: Vec<usize> = (0..nb).map(|_| rng.below(n)).collect();
        // naive reachability
        let mut reach = vec![vec![false; nb]; n];
        for (b, &t) in tips.iter().enumerate() {
            let mut stack = vec![t];
            while let Some(c) = stack.pop() {
                if reach[c][b] {
                    continue;
                }
                reach[c][b] = true;
                stack.extend(parents[c].iter().copied());
            }
        }
        let mut tip_text = String::new();
        for &t in &tips {
            tip_text.push_str(&oid(t));
            tip_text.push('\n');
        }
        let mut bi = BranchIndex::new(tip_text.as_bytes()).unwrap();
        let targets: Vec<usize> = (0..1 + rng.below(n)).map(|_| rng.below(n)).collect();
        let mut tt = String::new();
        for &t in &targets {
            tt.push_str(&oid(t));
            tt.push(' ');
        }
        bi.add_targets(tt.as_bytes()).unwrap();
        // topological order, children first: reverse creation order, reachable only
        let mut input = String::new();
        for k in (0..n).rev() {
            if !reach[k].iter().any(|&x| x) {
                continue;
            }
            input.push_str(&oid(k));
            for &p in &parents[k] {
                input.push(' ');
                input.push_str(&oid(p));
            }
            input.push('\n');
        }
        // feed in random chunks
        let bytes = input.as_bytes();
        let mut pos = 0;
        while pos < bytes.len() {
            let len = 1 + rng.below(50);
            let end = (pos + len).min(bytes.len());
            if bi.feed(&bytes[pos..end]) == Some(true) {
                break;
            }
            pos = end;
        }
        let mut seen = std::collections::HashSet::new();
        let mut ti = 0usize;
        for &t in &targets {
            if !seen.insert(t) {
                continue;
            }
            let mut expect: Vec<i32> = (0..nb).filter(|&b| reach[t][b]).map(|b| b as i32).collect();
            if let Some(&oldest) = expect.last() {
                expect.pop();
                expect.insert(0, oldest);
            }
            let got = bi.result(ti).map(|r| r.to_vec()).unwrap_or_default();
            assert_eq!(got, expect, "target {t}");
            ti += 1;
        }
    }
}

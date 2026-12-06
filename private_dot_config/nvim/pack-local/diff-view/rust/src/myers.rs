//! Myers diff with linear memory: middle-snake divide and conquer, O((N+M)·D) time,
//! O(N+M) memory, explicit work stack (no recursion). `d_cap` bounds the search depth
//! per box; a box that would need more is left unmatched (reported as one change).

#[derive(Default)]
pub struct MyersScratch {
    vf: Vec<i32>,
    vb: Vec<i32>,
    stack: Vec<(u32, u32, u32, u32)>,
}

impl MyersScratch {
    pub fn shrink(&mut self, used: usize) {
        if self.vf.capacity() > used.max(64) * 4 {
            self.vf = Vec::new();
            self.vb = Vec::new();
        }
        if self.stack.capacity() > 4096 {
            self.stack = Vec::new();
        }
    }
}

/// Middle snake of a vs b (both non-empty): (x0, y0, x1, y1) in box coordinates, or
/// None when no overlap is found within `d_cap` steps.
fn middle_snake(a: &[u32], b: &[u32], d_cap: i64, vf: &mut Vec<i32>, vb: &mut Vec<i32>) -> Option<(usize, usize, usize, usize)> {
    let n = a.len() as i64;
    let m = b.len() as i64;
    let delta = n - m;
    let odd = delta & 1 != 0;
    let dmax = (n + m + 1) / 2;
    let dlim = dmax.min(d_cap.max(1));
    let off = dlim + 2;
    let size = (2 * dlim + 5) as usize;
    vf.clear();
    vf.resize(size, 0);
    vb.clear();
    vb.resize(size, 0);
    let idx = |k: i64| (off + k) as usize;
    for d in 0..=dlim {
        // forward
        let kmin = (-d).max(-m);
        let kmax = d.min(n);
        let mut k = -d;
        while k <= d {
            if k < kmin || k > kmax {
                k += 2;
                continue;
            }
            let mut x = if k == -d || (k != d && vf[idx(k - 1)] < vf[idx(k + 1)]) {
                vf[idx(k + 1)] as i64
            } else {
                vf[idx(k - 1)] as i64 + 1
            };
            x = x.min(n).min(m + k).max(k.max(0));
            let mut y = x - k;
            let (x0, y0) = (x, y);
            while x < n && y < m && a[x as usize] == b[y as usize] {
                x += 1;
                y += 1;
            }
            vf[idx(k)] = x as i32;
            if odd {
                let c = delta - k;
                if c >= -(d - 1) && c <= d - 1 && c >= -m && c <= n && x + vb[idx(c)] as i64 >= n {
                    return Some((x0 as usize, y0 as usize, x as usize, y as usize));
                }
            }
            k += 2;
        }
        // backward (reversed coordinates)
        let mut c = -d;
        while c <= d {
            if c < kmin || c > kmax {
                c += 2;
                continue;
            }
            let mut x = if c == -d || (c != d && vb[idx(c - 1)] < vb[idx(c + 1)]) {
                vb[idx(c + 1)] as i64
            } else {
                vb[idx(c - 1)] as i64 + 1
            };
            x = x.min(n).min(m + c).max(c.max(0));
            let mut y = x - c;
            let (x0, y0) = (x, y);
            while x < n && y < m && a[(n - 1 - x) as usize] == b[(m - 1 - y) as usize] {
                x += 1;
                y += 1;
            }
            vb[idx(c)] = x as i32;
            if !odd {
                let k = delta - c;
                if k >= -d && k <= d && k >= -m && k <= n && x + vf[idx(k)] as i64 >= n {
                    return Some(((n - x) as usize, (m - y) as usize, (n - x0) as usize, (m - y0) as usize));
                }
            }
            c += 2;
        }
    }
    None
}

/// Matched pairs of a and b (indices relative to the slices), reported through
/// `on_match` in no particular order.
pub fn myers(a: &[u32], b: &[u32], d_cap: usize, s: &mut MyersScratch, on_match: &mut dyn FnMut(usize, usize)) {
    let MyersScratch { vf, vb, stack } = s;
    stack.clear();
    stack.push((0, a.len() as u32, 0, b.len() as u32));
    while let Some((a0, a1, b0, b1)) = stack.pop() {
        let (mut a0, mut a1, mut b0, mut b1) = (a0 as usize, a1 as usize, b0 as usize, b1 as usize);
        while a0 < a1 && b0 < b1 && a[a0] == b[b0] {
            on_match(a0, b0);
            a0 += 1;
            b0 += 1;
        }
        while a0 < a1 && b0 < b1 && a[a1 - 1] == b[b1 - 1] {
            a1 -= 1;
            b1 -= 1;
            on_match(a1, b1);
        }
        if a0 == a1 || b0 == b1 {
            continue;
        }
        if let Some((x0, y0, x1, y1)) = middle_snake(&a[a0..a1], &b[b0..b1], d_cap as i64, vf, vb) {
            // guard against a split that does not shrink the box
            let whole = (x0 == 0 && y0 == 0 && x1 == 0 && y1 == 0) || (x0 == a1 - a0 && y0 == b1 - b0);
            if whole {
                continue;
            }
            for k in 0..(x1 - x0) {
                on_match(a0 + x0 + k, b0 + y0 + k);
            }
            stack.push((a0 as u32, (a0 + x0) as u32, b0 as u32, (b0 + y0) as u32));
            stack.push(((a0 + x1) as u32, a1 as u32, (b0 + y1) as u32, b1 as u32));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lcs_len(a: &[u32], b: &[u32]) -> usize {
        let mut dp = vec![vec![0usize; b.len() + 1]; a.len() + 1];
        for i in 1..=a.len() {
            for j in 1..=b.len() {
                dp[i][j] = if a[i - 1] == b[j - 1] { dp[i - 1][j - 1] + 1 } else { dp[i - 1][j].max(dp[i][j - 1]) };
            }
        }
        dp[a.len()][b.len()]
    }

    #[test]
    fn minimal_and_valid() {
        let mut rng = crate::testutil::Rng(11);
        let mut s = MyersScratch::default();
        for _ in 0..20000 {
            let na = rng.below(14);
            let nb = rng.below(14);
            let alpha = 1 + rng.below(5) as u32;
            let a: Vec<u32> = (0..na).map(|_| rng.below(alpha as usize) as u32).collect();
            let b: Vec<u32> = (0..nb).map(|_| rng.below(alpha as usize) as u32).collect();
            let mut m: Vec<(usize, usize)> = Vec::new();
            myers(&a, &b, 1 << 20, &mut s, &mut |i, j| m.push((i, j)));
            m.sort();
            for w in m.windows(2) {
                assert!(w[0].0 < w[1].0 && w[0].1 < w[1].1, "not increasing {:?}", m);
            }
            for &(i, j) in &m {
                assert_eq!(a[i], b[j]);
            }
            assert_eq!(m.len(), lcs_len(&a, &b), "a={:?} b={:?} m={:?}", a, b, m);
        }
    }

    #[test]
    fn cap_gives_valid_result() {
        let mut rng = crate::testutil::Rng(5);
        let mut s = MyersScratch::default();
        for _ in 0..5000 {
            let a: Vec<u32> = (0..rng.below(40)).map(|_| rng.below(3) as u32).collect();
            let b: Vec<u32> = (0..rng.below(40)).map(|_| rng.below(3) as u32).collect();
            let mut m: Vec<(usize, usize)> = Vec::new();
            myers(&a, &b, 1 + rng.below(3), &mut s, &mut |i, j| m.push((i, j)));
            m.sort();
            for w in m.windows(2) {
                assert!(w[0].0 < w[1].0 && w[0].1 < w[1].1);
            }
            for &(i, j) in &m {
                assert_eq!(a[i], b[j]);
            }
        }
    }
}

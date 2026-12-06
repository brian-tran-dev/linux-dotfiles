//! One side of a file: its bytes in one buffer, each line followed by '\n', the start
//! offset of each line (plus an end sentinel) and a seeded hash per line.

use crate::hash::{hash_bytes, seed};

pub const MAGIC: u64 = 0x6476_646f_635f_7631; // "dvdoc_v1"

pub struct Doc {
    pub magic: u64,
    pub bytes: Vec<u8>,
    /// len = lines + 1; line i is bytes[starts[i] .. starts[i + 1] - 1] (without '\n').
    pub starts: Vec<u32>,
    pub hashes: Vec<u64>,
    /// Result records of the last diff with this document as the new side.
    pub result: Vec<i32>,
}

impl Default for Doc {
    fn default() -> Self {
        Self::new()
    }
}

/// Error for inputs a document cannot hold (over 4 GiB).
#[derive(Debug)]
pub struct TooLarge;

impl Doc {
    pub fn new() -> Doc {
        Doc { magic: MAGIC, bytes: Vec::new(), starts: vec![0], hashes: Vec::new(), result: Vec::new() }
    }

    #[inline]
    pub fn len(&self) -> usize {
        self.hashes.len()
    }

    #[inline]
    pub fn is_empty(&self) -> bool {
        self.hashes.is_empty()
    }

    #[inline]
    pub fn line(&self, i: usize) -> &[u8] {
        &self.bytes[self.starts[i] as usize..self.starts[i + 1] as usize - 1]
    }

    /// Byte offset and length of line i inside `bytes`.
    #[inline]
    pub fn span(&self, i: usize) -> (u32, u32) {
        (self.starts[i], self.starts[i + 1] - self.starts[i] - 1)
    }

    #[inline]
    pub fn eq_lines(&self, i: usize, j: usize) -> bool {
        self.hashes[i] == self.hashes[j] && self.line(i) == self.line(j)
    }

    /// Replace the whole content. Every line in `text` ends with '\n'; a missing final
    /// newline is added.
    pub fn set(&mut self, text: &[u8]) -> Result<usize, TooLarge> {
        let n = self.len();
        self.splice(0, n, text)
    }

    /// Replace lines [first, first + old_count) with the lines in `text`.
    pub fn splice(&mut self, first: usize, old_count: usize, text: &[u8]) -> Result<usize, TooLarge> {
        let n = self.len();
        let first = first.min(n);
        let old_count = old_count.min(n - first);
        let add_nl = !text.is_empty() && text[text.len() - 1] != b'\n';
        let new_len = text.len() + add_nl as usize;
        let b0 = self.starts[first] as usize;
        let b1 = self.starts[first + old_count] as usize;
        if self.bytes.len() - (b1 - b0) + new_len > u32::MAX as usize - 1 {
            return Err(TooLarge);
        }
        // bytes
        if add_nl {
            let mut owned = Vec::with_capacity(new_len);
            owned.extend_from_slice(text);
            owned.push(b'\n');
            self.bytes.splice(b0..b1, owned);
        } else {
            self.bytes.splice(b0..b1, text.iter().copied());
        }
        // starts of the new lines
        let mut new_starts: Vec<u32> = Vec::new();
        let mut pos = 0usize;
        while pos < new_len {
            new_starts.push((b0 + pos) as u32);
            let rest = &self.bytes[b0 + pos..b0 + new_len];
            match rest.iter().position(|&c| c == b'\n') {
                Some(k) => pos += k + 1,
                None => pos = new_len,
            }
        }
        let k = new_starts.len();
        let delta = new_len as i64 - (b1 - b0) as i64;
        // tail starts (including the end sentinel), shifted
        let tail: Vec<u32> = self.starts[first + old_count..].iter().map(|&s| (s as i64 + delta) as u32).collect();
        self.starts.truncate(first);
        self.starts.extend_from_slice(&new_starts);
        self.starts.extend_from_slice(&tail);
        // hashes
        let sd = seed();
        let mut new_hashes = Vec::with_capacity(k);
        for i in 0..k {
            let s = self.starts[first + i] as usize;
            let e = self.starts[first + i + 1] as usize - 1;
            new_hashes.push(hash_bytes(sd, &self.bytes[s..e]));
        }
        self.hashes.splice(first..first + old_count, new_hashes);
        Ok(self.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lines(d: &Doc) -> Vec<Vec<u8>> {
        (0..d.len()).map(|i| d.line(i).to_vec()).collect()
    }

    #[test]
    fn set_and_lines() {
        let mut d = Doc::new();
        assert_eq!(d.set(b"").unwrap(), 0);
        assert_eq!(d.set(b"\n").unwrap(), 1);
        assert_eq!(d.line(0), b"");
        assert_eq!(d.set(b"a\nbc\n").unwrap(), 2);
        assert_eq!(lines(&d), vec![b"a".to_vec(), b"bc".to_vec()]);
        assert_eq!(d.set(b"x\ny").unwrap(), 2);
        assert_eq!(d.line(1), b"y");
    }

    #[test]
    fn splice_matches_reload() {
        let mut rng = crate::testutil::Rng(7);
        for _ in 0..3000 {
            let n = rng.below(12);
            let mut v: Vec<String> = (0..n).map(|_| rng.word()).collect();
            let mut d = Doc::new();
            d.set(join(&v).as_bytes()).unwrap();
            for _ in 0..4 {
                let first = rng.below(v.len() + 1);
                let old = rng.below(v.len() - first + 1);
                let add: Vec<String> = (0..rng.below(4)).map(|_| rng.word()).collect();
                d.splice(first, old, join(&add).as_bytes()).unwrap();
                v.splice(first..first + old, add);
                let mut full = Doc::new();
                full.set(join(&v).as_bytes()).unwrap();
                assert_eq!(d.bytes, full.bytes);
                assert_eq!(d.starts, full.starts);
                assert_eq!(d.hashes, full.hashes);
            }
        }
    }

    fn join(v: &[String]) -> String {
        let mut s = String::new();
        for l in v {
            s.push_str(l);
            s.push('\n');
        }
        s
    }
}

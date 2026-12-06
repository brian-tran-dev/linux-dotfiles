//! Branch index: which branches contain each target commit, in one streaming pass over
//! `git rev-list --topo-order --parents` (children always before parents). Branch i
//! (sorted newest-updated first by the caller) owns bit i; bitsets are OR-ed into
//! parents as commits arrive and freed once a commit has arrived.

use std::collections::HashMap;

pub const MAGIC: u64 = 0x6476_6269_5f76_3100; // "dvbi_v1\0"

type Oid = [u8; 32];

pub struct BranchIndex {
    pub magic: u64,
    words: usize,
    nbranches: usize,
    waiting: HashMap<Oid, u32>, // commit -> slab slot
    slab: Vec<u64>,
    free: Vec<u32>,
    targets: HashMap<Oid, u32>,
    results: Vec<Option<Vec<i32>>>,
    remaining: usize,
    partial: Vec<u8>,
    done: bool,
}

fn hexval(c: u8) -> Option<u8> {
    match c {
        b'0'..=b'9' => Some(c - b'0'),
        b'a'..=b'f' => Some(c - b'a' + 10),
        b'A'..=b'F' => Some(c - b'A' + 10),
        _ => None,
    }
}

/// Parse a 40- or 64-digit hex id.
pub fn parse_oid(s: &[u8]) -> Option<Oid> {
    if s.len() != 40 && s.len() != 64 {
        return None;
    }
    let mut out = [0u8; 32];
    for (k, pair) in s.chunks_exact(2).enumerate() {
        out[k] = hexval(pair[0])? << 4 | hexval(pair[1])?;
    }
    Some(out)
}

fn split_ids(text: &[u8]) -> impl Iterator<Item = &[u8]> {
    text.split(|&c| c == b'\n' || c == b' ' || c == b'\t' || c == b'\r').filter(|t| !t.is_empty())
}

impl BranchIndex {
    /// `tips`: hex ids separated by whitespace, in branch order (bit i = i-th tip).
    pub fn new(tips: &[u8]) -> Option<BranchIndex> {
        let ids: Vec<Oid> = split_ids(tips).map(parse_oid).collect::<Option<Vec<_>>>()?;
        let nbranches = ids.len();
        let words = nbranches.div_ceil(64).max(1);
        let mut bi = BranchIndex {
            magic: MAGIC,
            words,
            nbranches,
            waiting: HashMap::new(),
            slab: Vec::new(),
            free: Vec::new(),
            targets: HashMap::new(),
            results: Vec::new(),
            remaining: 0,
            partial: Vec::new(),
            done: false,
        };
        for (i, oid) in ids.iter().enumerate() {
            let slot = bi.slot_for(oid);
            bi.slab[slot as usize * words + i / 64] |= 1u64 << (i % 64);
        }
        Some(bi)
    }

    fn alloc(&mut self) -> u32 {
        if let Some(s) = self.free.pop() {
            let w = self.words;
            self.slab[s as usize * w..(s as usize + 1) * w].fill(0);
            s
        } else {
            let s = (self.slab.len() / self.words) as u32;
            self.slab.resize(self.slab.len() + self.words, 0);
            s
        }
    }

    fn slot_for(&mut self, oid: &Oid) -> u32 {
        if let Some(&s) = self.waiting.get(oid) {
            return s;
        }
        let s = self.alloc();
        self.waiting.insert(*oid, s);
        s
    }

    /// Add target commits; returns how many were new.
    pub fn add_targets(&mut self, hex: &[u8]) -> Option<usize> {
        let mut added = 0;
        for t in split_ids(hex) {
            let oid = parse_oid(t)?;
            if !self.targets.contains_key(&oid) {
                self.targets.insert(oid, self.results.len() as u32);
                self.results.push(None);
                self.remaining += 1;
                added += 1;
            }
        }
        if added > 0 {
            self.done = false;
        }
        Some(added)
    }

    fn display_order(&self, slot: u32) -> Vec<i32> {
        let w = self.words;
        let bits = &self.slab[slot as usize * w..(slot as usize + 1) * w];
        let mut set: Vec<i32> = Vec::new();
        for (k, &word) in bits.iter().enumerate() {
            let mut x = word;
            while x != 0 {
                let b = x.trailing_zeros() as usize;
                let idx = k * 64 + b;
                if idx < self.nbranches {
                    set.push(idx as i32);
                }
                x &= x - 1;
            }
        }
        if let Some(&oldest) = set.last() {
            let mut out = Vec::with_capacity(set.len());
            out.push(oldest);
            out.extend_from_slice(&set[..set.len() - 1]);
            out
        } else {
            set
        }
    }

    fn commit(&mut self, line: &[u8]) -> Option<()> {
        let mut it = split_ids(line);
        let first = match it.next() {
            Some(f) => f,
            None => return Some(()),
        };
        let oid = parse_oid(first)?;
        let slot = match self.waiting.remove(&oid) {
            Some(s) => s,
            None => self.alloc(), // not reachable from a tip: empty set
        };
        if let Some(&t) = self.targets.get(&oid) {
            if self.results[t as usize].is_none() {
                self.results[t as usize] = Some(self.display_order(slot));
                self.remaining -= 1;
            }
        }
        let w = self.words;
        for p in it {
            let poid = parse_oid(p)?;
            let ps = self.slot_for(&poid);
            for k in 0..w {
                let v = self.slab[slot as usize * w + k];
                self.slab[ps as usize * w + k] |= v;
            }
        }
        self.free.push(slot);
        Some(())
    }

    /// Feed `rev-list --parents` output. Ok(true) once every target has arrived.
    pub fn feed(&mut self, data: &[u8]) -> Option<bool> {
        if self.done {
            return Some(true);
        }
        let mut start = 0;
        for (i, &c) in data.iter().enumerate() {
            if c == b'\n' {
                if self.partial.is_empty() {
                    self.commit(&data[start..i])?;
                } else {
                    self.partial.extend_from_slice(&data[start..i]);
                    let line = std::mem::take(&mut self.partial);
                    self.commit(&line)?;
                }
                start = i + 1;
                if self.remaining == 0 && !self.targets.is_empty() {
                    self.done = true;
                    return Some(true);
                }
            }
        }
        self.partial.extend_from_slice(&data[start..]);
        if self.partial.len() > 1 << 20 {
            return None; // not rev-list output
        }
        Some(self.remaining == 0 && !self.targets.is_empty())
    }

    pub fn result(&self, target: usize) -> Option<&[i32]> {
        self.results.get(target)?.as_deref()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(n: u8) -> String {
        format!("{:040x}", n as u128 + 1)
    }

    #[test]
    fn linear_and_merge() {
        // c1 <- c2 <- c3 (main, old)   c2 <- c4 (feature, newest)  c5 merges c3+c4 (topic)
        let tips = format!("{}\n{}\n{}\n", hex(5), hex(4), hex(3)); // bit0 topic(c5) newest, bit1 feature(c4), bit2 main(c3) oldest
        let mut bi = BranchIndex::new(tips.as_bytes()).unwrap();
        bi.add_targets(format!("{} {} {}", hex(1), hex(3), hex(4)).as_bytes()).unwrap();
        let input = format!(
            "{} {} {}\n{} {}\n{} {}\n{} {}\n{}\n",
            hex(5), hex(3), hex(4),
            hex(4), hex(2),
            hex(3), hex(2),
            hex(2), hex(1),
            hex(1)
        );
        let (a, b) = input.as_bytes().split_at(37);
        assert_eq!(bi.feed(a), Some(false));
        assert_eq!(bi.feed(b), Some(true));
        // c1 in all: oldest (main, bit2) first then newest-first: topic(0), feature(1)
        assert_eq!(bi.result(0).unwrap(), &[2, 0, 1]);
        // c3: main + topic -> main first, then topic
        assert_eq!(bi.result(1).unwrap(), &[2, 0]);
        // c4: feature + topic -> feature (bit1) is the oldest of the two
        assert_eq!(bi.result(2).unwrap(), &[1, 0]);
    }
}

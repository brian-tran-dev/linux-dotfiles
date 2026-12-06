//! Seeded multiply-mix hash over 8 bytes at a time. The seed is random per process
//! (std's RandomState), so crafted file contents cannot force collisions; equal hashes
//! are always confirmed by comparing bytes.

use std::collections::hash_map::RandomState;
use std::hash::{BuildHasher, Hasher};
use std::sync::OnceLock;

static SEED: OnceLock<u64> = OnceLock::new();

pub fn seed() -> u64 {
    *SEED.get_or_init(|| {
        let mut h = RandomState::new().build_hasher();
        h.write_u64(0x9e37_79b9_7f4a_7c15);
        h.finish() | 1
    })
}

const K1: u64 = 0x9e37_79b9_7f4a_7c15;
const K2: u64 = 0xff51_afd7_ed55_8ccd;
const K3: u64 = 0xc4ce_b9fe_1a85_ec53;

#[inline]
pub fn hash_bytes(seed: u64, s: &[u8]) -> u64 {
    let mut h = seed ^ (s.len() as u64).wrapping_mul(K1);
    let mut chunks = s.chunks_exact(8);
    for c in &mut chunks {
        let v = u64::from_le_bytes([c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7]]);
        h = (h ^ v).wrapping_mul(K2);
        h ^= h >> 31;
    }
    let rem = chunks.remainder();
    if !rem.is_empty() {
        let mut buf = [0u8; 8];
        buf[..rem.len()].copy_from_slice(rem);
        h = (h ^ u64::from_le_bytes(buf)).wrapping_mul(K2);
        h ^= h >> 31;
    }
    h ^= h >> 33;
    h = h.wrapping_mul(K3);
    h ^= h >> 29;
    h
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn distinct_lengths_and_tails() {
        let s = seed();
        assert_ne!(hash_bytes(s, b""), hash_bytes(s, b"\0"));
        assert_ne!(hash_bytes(s, b"abcdefgh"), hash_bytes(s, b"abcdefgh\0"));
        assert_eq!(hash_bytes(s, b"same"), hash_bytes(s, b"same"));
    }
}

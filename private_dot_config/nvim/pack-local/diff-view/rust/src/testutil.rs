//! Tiny deterministic PRNG for tests (xorshift64*).
pub struct Rng(pub u64);

impl Rng {
    pub fn next(&mut self) -> u64 {
        let mut x = self.0 | 1;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.0 = x;
        x.wrapping_mul(0x2545_f491_4f6c_dd1d)
    }
    pub fn below(&mut self, n: usize) -> usize {
        if n == 0 {
            0
        } else {
            (self.next() % n as u64) as usize
        }
    }
    pub fn word(&mut self) -> String {
        const W: [&str; 12] = ["a", "b", "foo", "bar", "", "  x = 1", "end", "}", "fn f() {", "\tret", "é", "日本"];
        W[self.below(W.len())].to_string()
    }
}

//! Open-addressing intern table (power-of-two size, linear probing). Keys are byte
//! ranges inside one of two buffers (old / new side); values are dense ids from 0.

pub const EMPTY: u32 = u32::MAX;

#[derive(Default)]
pub struct Intern {
    h: Vec<u64>,
    id: Vec<u32>,
    side: Vec<u8>,
    st: Vec<u32>,
    ln: Vec<u32>,
    mask: usize,
    pub count: u32,
}

impl Intern {
    /// Prepare for up to `n` distinct keys (load factor <= 0.5).
    pub fn reset(&mut self, n: usize) {
        let size = (n.max(8) * 2).next_power_of_two();
        if self.id.len() < size || self.id.len() > size * 8 {
            self.h = vec![0; size];
            self.id = vec![EMPTY; size];
            self.side = vec![0; size];
            self.st = vec![0; size];
            self.ln = vec![0; size];
        } else {
            self.id[..size].fill(EMPTY);
        }
        self.mask = size - 1;
        self.count = 0;
    }

    #[inline]
    pub fn get(&mut self, h: u64, side: u8, st: u32, ln: u32, bufs: [&[u8]; 2]) -> u32 {
        let key = &bufs[side as usize][st as usize..(st + ln) as usize];
        let mut i = ((h ^ (h >> 29)) as usize) & self.mask;
        loop {
            let e = self.id[i];
            if e == EMPTY {
                self.h[i] = h;
                self.id[i] = self.count;
                self.side[i] = side;
                self.st[i] = st;
                self.ln[i] = ln;
                self.count += 1;
                return self.count - 1;
            }
            if self.h[i] == h && self.ln[i] == ln {
                let s = self.st[i] as usize;
                if &bufs[self.side[i] as usize][s..s + ln as usize] == key {
                    return e;
                }
            }
            i = (i + 1) & self.mask;
        }
    }

    /// Release memory when it grew far beyond the last request.
    pub fn shrink(&mut self, used: usize) {
        let want = (used.max(8) * 2).next_power_of_two();
        if self.id.len() > want * 4 {
            *self = Intern::default();
        }
    }
}

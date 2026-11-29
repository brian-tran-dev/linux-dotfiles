//! md_render_core: line scanning and table layout for the md-render Neovim plugin.
//!
//! Loaded from Lua through LuaJIT FFI. Every exported function takes a byte
//! buffer (ptr, len) and writes i32 results into a caller-owned buffer
//! (out, cap). Return value:
//!   >= 0          number of i32 written
//!   < 0 (not MIN) buffer too small: -(needed); call again with a bigger buffer
//!   i64::MIN      invalid arguments (null pointer with non-zero length)
//! `unsafe` is confined to turning the raw pointers into slices.

pub mod inline;
pub mod scan;
pub mod table;
pub mod width;
mod width_table;

pub const ABI_VERSION: u32 = 1;
const INVALID: i64 = i64::MIN;

/// Build a byte slice from FFI arguments, validating the pointer.
fn input<'a>(ptr: *const u8, len: usize) -> Option<&'a [u8]> {
    if len == 0 {
        return Some(&[]);
    }
    if ptr.is_null() || len > isize::MAX as usize {
        return None;
    }
    // SAFETY: ptr is non-null and the caller guarantees `len` readable bytes
    // that stay alive and unmodified for the duration of this call.
    Some(unsafe { std::slice::from_raw_parts(ptr, len) })
}

/// Copy results into the caller's buffer.
fn output(data: &[i32], out: *mut i32, cap: usize) -> i64 {
    if data.is_empty() {
        return 0;
    }
    if data.len() > cap {
        return -(data.len() as i64);
    }
    if out.is_null() {
        return INVALID;
    }
    // SAFETY: out is non-null and the caller guarantees room for `cap` i32
    // values; we write data.len() <= cap of them.
    let dst = unsafe { std::slice::from_raw_parts_mut(out, data.len()) };
    dst.copy_from_slice(data);
    data.len() as i64
}

fn lines(text: &[u8]) -> Vec<&[u8]> {
    text.split(|&b| b == b'\n').collect()
}

#[no_mangle]
pub extern "C" fn mdr_abi_version() -> u32 {
    ABI_VERSION
}

/// Scan lines (joined with '\n'): 4 i32 per line (kind, aux, c1, c2).
#[no_mangle]
pub extern "C" fn mdr_scan(text: *const u8, len: usize, out: *mut i32, cap: usize) -> i64 {
    let Some(text) = input(text, len) else { return INVALID };
    output(&scan::scan(&lines(text)), out, cap)
}

/// Measure a table (rows joined with '\n'); see table::measure for the layout.
#[no_mangle]
pub extern "C" fn mdr_table(text: *const u8, len: usize, mode: i32, icon_w: i32, out: *mut i32, cap: usize) -> i64 {
    let Some(text) = input(text, len) else { return INVALID };
    if !(0..=2).contains(&mode) || !(0..=16).contains(&icon_w) {
        return INVALID;
    }
    output(&table::measure(&lines(text), mode, icon_w), out, cap)
}

/// Link/image icon positions in one line: flat (col, type).
#[no_mangle]
pub extern "C" fn mdr_links(text: *const u8, len: usize, out: *mut i32, cap: usize) -> i64 {
    let Some(text) = input(text, len) else { return INVALID };
    output(&table::links(text), out, cap)
}

/// Display width of an inline string under a conceal mode (used by tests).
#[no_mangle]
pub extern "C" fn mdr_width(text: *const u8, len: usize, mode: i32) -> i64 {
    let Some(text) = input(text, len) else { return INVALID };
    if !(0..=2).contains(&mode) {
        return INVALID;
    }
    inline::conceal_width(text, mode) as i64
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Tiny deterministic PRNG (no dependencies).
    struct Rng(u64);
    impl Rng {
        fn next(&mut self) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0
        }
    }

    #[test]
    fn fuzz_never_panics() {
        let pieces: &[&[u8]] = &[
            b"*", b"**", b"_", b"~~", b"`", b"[", b"]", b"(", b")", b"![", b"\\", b"<", b">", b"&lt;", b"&", b";",
            b" ", b"a", b"|", b":", b"-", b"#", b">", b"\n", b"```", b"- [ ] ", "中".as_bytes(), "👍🏽".as_bytes(),
            &[0xff], &[0xe4, 0xb8], b"http://x", b"\"t\"", b"\t",
        ];
        let mut rng = Rng(0x9E3779B97F4A7C15);
        for _ in 0..200_000 {
            let mut s = Vec::new();
            for _ in 0..(rng.next() % 14) {
                s.extend_from_slice(pieces[(rng.next() % pieces.len() as u64) as usize]);
            }
            let _ = inline::conceal_width(&s, 2);
            let _ = inline::conceal_width(&s, 1);
            let _ = table::links(&s);
            let ls = lines(&s);
            let _ = scan::scan(&ls);
            let _ = table::measure(&ls, 2, 2);
        }
    }

    #[test]
    fn ffi_buffer_protocol() {
        let text = b"| a | b |\n|---|---|\n| 1 | 2 |";
        let need = mdr_table(text.as_ptr(), text.len(), 2, 2, std::ptr::null_mut(), 0);
        assert!(need < 0 && need != INVALID);
        let mut buf = vec![0i32; (-need) as usize];
        let got = mdr_table(text.as_ptr(), text.len(), 2, 2, buf.as_mut_ptr(), buf.len());
        assert_eq!(got, -need);
        assert_eq!(mdr_scan(std::ptr::null(), 5, buf.as_mut_ptr(), buf.len()), INVALID);
        assert_eq!(mdr_width(b"**ab**".as_ptr(), 6, 2), 2);
    }
}

# Rust core

## What it does
- `mdr_scan` — classifies lines (4 ints per line: kind, aux, c1, c2).
- `mdr_table` — splits and measures a table: per cell row, start, end, concealed width, raw width, kind, alignment, dash insert column, link icons.
- `mdr_links` — link/image icon positions in a line.
- `mdr_width` — concealed width of an inline string (tests).
- `mdr_abi_version` — must equal the Lua side's ABI (currently 1) or the library is ignored.

## FFI protocol
- Inputs are `(const char*, size_t)` byte buffers (Lua strings passed zero-copy).
- Outputs go into a caller-owned `int32_t` buffer; return `>= 0` count written, `-(needed)` when the buffer is too small (Lua grows it and retries), `i64::MIN` for invalid arguments.
- `unsafe` only converts the raw pointers to slices after null/length checks; everything else is safe Rust with bounds-checked access.

## Safety
- Zero dependencies (std only), no `build.rs`, no I/O, no network.
- `panic = "abort"` in release: the core is fuzzed for panics (`cargo test`, 200,000 random inputs in debug mode with overflow checks).

## Lua fallback
- `lua/md_render/{scan,tablecore,inline,width}.lua` implement the same algorithms line for line.
- The incremental re-scan (`lua/md_render/incremental.lua`) only calls the backend's `scan` on slices, so it works the same with both.
- Used automatically when `lib/` has no library or it fails to load; `:MdRenderInfo` shows which backend is active.

## Width tables
- `tools/gen_width.lua` generates `lua/md_render/width_table.lua` and `rust/src/width_table.rs` from the running Neovim (`strdisplaywidth` per codepoint, cluster classes detected from what Neovim draws). Re-run after a Neovim upgrade: `nvim --clean --headless -l tools/gen_width.lua`.

## Tests
- `tests/test_width.lua` — Lua width == `strdisplaywidth` on 20,000+ strings.
- `tests/test_inline_oracle.lua` — concealed widths vs Neovim's real treesitter conceal.
- `tests/test_equality.lua` — Rust == Lua for scan / table / links / width on real documents and 3,000 fuzz rounds.
- `tests/test_render.lua`, `tests/test_edit.lua` — end-to-end extmarks, table alignment and fill characters (screen checked), anti-conceal, debounced re-layout.
- `tests/test_incremental.lua` — incremental re-scan == full scan, and incremental rendering == fresh full render, on targeted cases and 2,500 random edit rounds per backend.
- `tests/test_lifecycle.lua` — edits seen through `nvim_buf_attach`, `:w`, `:checktime`, `:e!`, undo, unload/reload, and no leaked states or timers.
- `tests/test_ts.lua` — markdown query tuning on `$VIMRUNTIME` and installed nvim-treesitter queries, fence lines on screen, deferred code-block injections and idle preparation.
- `tests/run_all.lua` runs them all; Rust unit tests: `CARGO_TARGET_DIR=$(mktemp -d) cargo test --offline` in `rust/`, then delete that directory.

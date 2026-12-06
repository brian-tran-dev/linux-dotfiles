# Build

## `:DiffViewBuild`
- Runs `cargo build --release --offline --locked --manifest-path rust/Cargo.toml` asynchronously (`vim.system` argument list).
- `CARGO_TARGET_DIR` is a fresh temporary directory from `vim.fn.tempname()` (outside the config).
- On success the library is copied to `lib/libdiff_view_core.so` (`.dylib` / `.dll` on other systems) through a `.new` file + rename, mode `0644`.
- The temporary directory is deleted on success and on failure; no `target/` folder is ever created under the config.
- If a library was already loaded in this Neovim, restart to use the new one (LuaJIT cannot unload a library).
- `scripts/bootstrap.lua` runs the same build on a new machine.

## Release profile
- `opt-level = 3`, `lto = "fat"`, `codegen-units = 1`, `panic = "abort"`, `strip = true`.

## On disk
- `rust/` — source, `Cargo.toml`, `Cargo.lock` (no dependencies).
- `lib/` — the built library only (not committed to chezmoi; rebuilt by the bootstrap script).
- Nothing is cached or logged.

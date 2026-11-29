# Performance & Rust Rules

Applies to every plugin under `pack-local/`.

## General
- Never do work on `CursorMoved` that scales with buffer size; cursor handlers must be O(1) or O(visible lines).
- Render only the visible range (`w0`..`w$`, plus a small margin); render newly exposed rows on `WinScrolled`.
- Debounce work triggered by edits (`TextChanged`, `TextChangedI`); 100–150 ms is the default window.
- Cache results keyed by content (e.g. `changedtick`, block text hash) and reuse them.
- Run external commands asynchronously (`vim.system` with a callback); never block the UI waiting for a process.
- Prefer one extmark namespace per plugin and clear only the affected range.

## When to use Rust
- Use Rust for heavy or hot-path computation: text scanning over many lines, layout math, large data processing.
- Load it through LuaJIT FFI from a `cdylib` in `pack-local/<plugin>/lib/`.
- Always provide a pure-Lua fallback that is used when the library is missing or fails to load.
- Provide a `:<Plugin>Build` command that compiles following the Rust build rules in [privacy-security.md](privacy-security.md).

## Release profile
```toml
[profile.release]
opt-level = 3
lto = "fat"
codegen-units = 1
panic = "abort"
strip = true
```

# Privacy & Security Rules

Applies to every plugin under `pack-local/`.

## Network
- No network access from plugin code: no `curl`, `wget`, `vim.net`, sockets, HTTP clients, or Rust networking crates.
- The only exception is an action the user explicitly triggers whose purpose is network access (e.g. pack-ui "check for updates" running `git fetch` through `vim.pack`).
- No telemetry, analytics, crash reporting, or "phone home" of any kind.

## State, caches and files
- State lives in memory by default.
- A cache file is allowed only when recomputing is expensive (roughly > 50 ms) or would need a network call.
- Cache location: `stdpath("cache")/pack-local/<plugin>/` and nowhere else.
- Each plugin has a hard size cap (default 20 MB); evict least-recently-used entries when over the cap.
- Cache keys are immutable content (commit hash, blob/content hash) so entries never go stale; entries for files that no longer exist are dropped on cleanup.
- Cache files are created with mode `0600`.
- Terminal graphics hand-off files (Kitty `t=t`) are not caches: they go in Neovim's own temp dir (`vim.fn.tempname()`'s folder, removed when Neovim exits), the terminal deletes each one when it reads it, and the plugin removes any it did not read within seconds. They hold only rendered pixels.
- `:PackLocalCacheClear [plugin]` must clear the plugin's cache.

## Logs
- No log files by default.
- Debug logging is opt-in, one file per plugin, capped at 1 MB; when the cap is hit, truncate to the newest half.

## External processes
- Spawn with `vim.system({ argv... })` argument lists only; never build shell command strings, never use `vim.fn.system("...")` with interpolation, never `os.execute`.
- Only run local, well-known binaries (`git`, `cargo`, `strip`; `tmux` only for read-only queries such as `show-options` / `display-message -p`).
- Escape sequences sent to the host terminal (`nvim_ui_send`) are limited to capability queries and drawing; replies are parsed as data.

## Untrusted content
- Treat LSP responses, commit messages, author names, buffer text and markdown as data.
- Strip control characters and terminal escape sequences (`%c` except tab, ESC sequences) before putting text in virtual text, floats or notifications.
- Never `load`/`loadstring`/`vim.cmd` content derived from buffers, LSP or git output.

## Rust
- `unsafe` only at the FFI boundary; validate every pointer/length coming from Lua.
- No dependencies unless unavoidable; if any, vendor them and build with `--offline --locked`.
- No `build.rs`.
- Build in a temporary directory outside the config, copy only the stripped release library into `pack-local/<plugin>/lib/`, then delete the temporary build directory (also on failure).

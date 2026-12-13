# AGENTS.md

Guide for working in this Neovim (0.12.6) config.

## Where things are
- `init.lua` — options, general keymaps, then loads `lua/config/ui.lua`, plugins, diagnostics, folds.
- `lua/config/` — core configuration: `pack.lua` (vim.pack helpers), `ui.lua` (ui2 + LSP progress), `fold.lua`, `diagnostic.lua`, `kitty_scrollback.lua`, `ibus.lua` (IBus English outside insert mode), `mason_tools.lua` (everything Mason installs).
- `lua/plugins/<name>.lua` — one plain-Lua loader per plugin group: `require("config.pack").add({...})` or `add_local("<name>")`, then `setup()`, then keymaps. Loaded alphabetically.
- `pack-local/<name>/` — plugins written for this config. Index: [pack-local/index.md](pack-local/index.md).
- `ftplugin/` — per-filetype settings (pencil, TeX compile).
- `scripts/bootstrap.sh` — new-machine setup (requirements check, plugins, parsers, Mason, blink binary, md-render build, tests); see [docs/setup.md](docs/setup.md).
- `tests/` — config-level headless tests. Each pack-local plugin also has its own `tests/`.
- `nvim-pack-lock.json` — pinned plugin revisions (keep in git).

## How to read the docs
- Start at [docs/index.md](docs/index.md): one file per configured feature (`docs/<feature>.md`) with its behavior and keymaps.
- For a local plugin, read `pack-local/<name>/specs/index.md`, then the feature spec it links to (`pack-local/<name>/specs/<feature>.md`).
- Every `index.md` lists the files in its folder with a one-line description; keep it updated when adding or removing files.

## Rules for local plugins
- Read and follow [pack-local/rules/index.md](pack-local/rules/index.md) before writing or changing anything in `pack-local/`.
- In short: no network or telemetry, bounded caches only under `stdpath("cache")/pack-local/`, no growing logs, argv-only process spawning, sanitize untrusted text, Rust for heavy computation with a Lua fallback, Rust built in a temp dir with only the stripped library kept in `lib/`.

## When changing the config
- Adding a feature: update or add `docs/<feature>.md` and `docs/index.md`.
- Adding a local plugin: follow `pack-local/rules/structure.md`, add its `specs/`, and list it in `pack-local/index.md`.
- Verify headless on 0.12.6: `nvim --headless -c 'qa'` must start without errors; run the relevant `tests/` with `nvim --clean --headless -l <file>`.

# Plugin Management

## Manager
- Plugins are managed by Neovim's built-in `vim.pack` (0.12+); lazy.nvim is no longer used.
- Installed plugins live in `~/.local/share/nvim/site/pack/core/opt/<name>/`.
- Exact revisions are pinned in `nvim-pack-lock.json` (commit it with the config).
- Every actual update is logged by core in `~/.local/state/nvim/log/nvim-pack.log`.

## Loader convention
- `init.lua` calls `require("config.pack").load_all()`, which sources every `lua/plugins/*.lua` alphabetically.
- Each plugin file is plain Lua: `require("config.pack").add({ ... })`, then `setup()` calls, then keymaps.
- `add()` accepts `"owner/repo"` or `{ "owner/repo", version = "main" | vim.version.range("1.*") }`.
- A failing plugin file is reported with `vim.notify` and does not stop the others.
- First install asks for confirmation; `vim.g.pack_confirm = false` skips it (headless tests).
- No lazy-loading: everything loads at startup (measured cost of the formerly lazy plugins: ~25–40 ms).

## Build hooks
- `require("config.pack").on_change(name, fn)` runs `fn` after a plugin is installed or updated (`PackChanged`).
- Used by `treesitter.lua` to run `:TSUpdate` (was lazy's `build = ":TSUpdate"`).
- blink.cmp is pinned to a v1 release tag so it downloads its prebuilt fuzzy-matcher binary itself.

## Local plugins
- Plugins written for this config live in `pack-local/<name>/` and are added with `require("config.pack").add_local("<name>")`.
- `pack-local/core` (shared cache/sanitize helpers) is added by `init.lua` before any plugin file.
- See [../pack-local/index.md](../pack-local/index.md).

## Dashboard
- `<leader>pp` or `:PackUI` opens the pack-ui panel (update, check, restore lockfile, delete/clean, log, open repo, jump to loader).
- Check (`c`) fetches at most 8 plugins at a time, never prompts for credentials (git or ssh) and gives up on a plugin after 60 s; failures show as `check failed: <reason>`, and a count from before an update shows `needs re-check`.
- `<leader>lp` searches plugin loader files and pack-local plugins with the snacks picker.

## Common tasks
- Update everything: `:PackUI` then `U` (or `:lua vim.pack.update()`), review the confirm buffer, `:write` to apply.
- Roll back to the lockfile: `:PackUI` then `L` (or `:lua vim.pack.update(nil, { target = "lockfile" })`).
- Remove a plugin: delete it from its `lua/plugins/*.lua` file, restart, then `:PackUI` → `X` to clean inactive plugins.
- Health: `:checkhealth vim.pack`.

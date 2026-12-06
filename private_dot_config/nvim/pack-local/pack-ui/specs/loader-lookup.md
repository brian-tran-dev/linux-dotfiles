# Loader lookup

## Behavior
- `<CR>` on a row opens the file in `lua/plugins/` that loads the plugin, with the cursor on the matching line, and closes the panel.
- Shows a warning when no loader mentions the plugin.

## Matching
- vim.pack plugins: searches for `"owner/repo"` (from a GitHub `src`), then the full `src`, then the plugin name.
- Local plugins: searches for `add_local("<name>")`.
- Files are searched in alphabetical order; the first match wins.

## Tests
- `nvim --clean --headless -l pack-local/pack-ui/tests/pack_ui_spec.lua`
- Uses a stubbed `vim.pack.get`, a fake config folder, and local git repos as "remotes" (no network) to check rows, keymaps, loader lookup, delete/clean rules, the update check, stale counts after an update, and the cache.
- `nvim --clean --headless -l pack-local/pack-ui/tests/check_spec.lua` — update-check robustness: fake `ssh` programs on `PATH` stand in for a remote that hangs or refuses (no network); checks the timeout, process-group kill, `GIT_TERMINAL_PROMPT`/BatchMode and respect for the user's ssh command, Lua errors and malformed entries, the parallel limit, and that the panel leaves "checking" and `c` works again.
- Both tests point `XDG_CACHE_HOME` at a temp folder, so the real cache is never touched.

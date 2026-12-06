# Actions

## Keys
- `u` — update the plugin under the cursor: closes the panel and runs `vim.pack.update({ name })`, which opens vim.pack's confirmation buffer (`:write` to apply, `:quit` to cancel).
- `U` — update all plugins the same way (`vim.pack.update()`).
- `c` — check for updates (see [update-check.md](update-check.md)); ignored while a check runs.
- `L` — restore every plugin to the lockfile revision: `vim.pack.update(nil, { target = "lockfile" })`, reviewed in the confirmation buffer.
- `d` — delete the plugin under the cursor from disk (`vim.pack.del`) after a yes/no prompt; refused for active plugins.
- `X` — delete every inactive plugin after one prompt listing them.
- `o` — open the plugin's repository URL in the browser (`vim.ui.open`); only `http(s)` sources.
- `l` — open `stdpath("log")/nvim-pack.log` read-only in a new tab, at the end.
- `<CR>` — jump to the loader file (see [loader-lookup.md](loader-lookup.md)).
- `R` — refresh the panel.
- `q` / `<Esc>` / `<C-c>` — close.

## Rules
- Actions that change plugins always go through vim.pack's own confirmation buffer or a yes/no prompt.
- Local plugins can't be updated, deleted or opened in a browser; a warning explains why.
- To remove an active plugin: delete it from `lua/plugins`, restart Neovim, then press `d` or `X`.

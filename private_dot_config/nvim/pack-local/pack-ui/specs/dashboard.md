# Dashboard

## Opening
- `:PackUI` or `<leader>pp` ("Plugin Panel") opens a centered floating window (80% × 75% of the editor).
- Rounded border, title " Plugins ", uses `NormalFloat`/`FloatBorder`, cursorline on, no wrap.
- Opening again while it is open focuses and refreshes it.
- `q`, `<Esc>` or `<C-c>` closes it.

## Layout
- Line 1: `vim.pack` title, counts (managed · active · local) and when updates were last checked, with `· N failed` when plugins failed; during a check, its progress (`checking for updates… N/M`).
- Line 2: every action key with its label.
- "Plugins" section: one row per `vim.pack.get()` plugin, sorted by name.
- "Local (pack-local/)" section: every folder in `pack-local/` except `rules/`, marked `local`.
- The cursor starts on the first plugin row.

## Plugin rows
- `●` active (added this session) or `○` inactive (on disk but not loaded).
- Name, version (`default branch`, a branch/tag/commit string, or the semver range like `1.0.0 - 2.0.0`), short revision.
- Status: `inactive`, `↑ N new commits` after a check, `up to date`, `check failed: <reason>`, or `needs re-check` when the plugin's revision changed since the check (see [update-check.md](update-check.md)).
- Uses `vim.pack.get(nil, { info = false })` so opening the panel does not run git for every plugin.

## Highlights
- `PackUiTitle`, `PackUiSection` → `Title`; `PackUiKey` → `Special`; `PackUiDim`, `PackUiInactive` → `Comment`.
- `PackUiActive` → `DiagnosticOk`; `PackUiUpdate` → `DiagnosticWarn`; `PackUiError` → `DiagnosticError`; `PackUiLocal` → `Function`.
- All are `default` links re-applied on `ColorScheme`.

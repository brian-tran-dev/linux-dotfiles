# Highlights & options

## Setup options (`require("diff_view").setup({...})`)
- `default_view` (`"single"`) — view mode for new sessions: `"single"` or `"multiple"`.
- `side_width` (`35`) — side menu width in columns.
- `preview_debounce_ms` (`60`) — delay before the main area follows the side-menu cursor.
- `edit_debounce_ms` (`120`) — delay before re-diffing after edits.
- `cache_mb` (`32`) — in-memory cache cap for file documents and results.
- `max_file_mb` (`10`) — larger files are not diffed.
- `word_diff_max_lines` (`1000`) — larger changed blocks get line highlights only.
- `max_cost` (`4096`) — diff cost cap per range (see [diff-engine.md](diff-engine.md)).
- `flatten_dirs` (`true`) — show single-child folder chains on one row.
- `icons` (`true`) — file and folder icons from mini.icons.
- `wrap_filetypes` (`{ "markdown" }`) — files of these filetypes soft-wrap in both views (`wrap`, `linebreak`, `breakindent`, `nolist`); synced scrolling and connector bands follow the wrapped rows. Other files: `nowrap` in the multi view, the window's own `wrap` in the single view.
- `title_max_lines` (`3`) — rows a panel title may wrap onto in the title strip; longer titles lose their middle (see [layout.md](layout.md)).
- `commit_list_max` (`5000`) — commits listed by `:dsingle` without an argument.
- `search_max_mb` (`100`) — text `<leader>fg` reads in all (both sides of every file); files after that are skipped (see [search.md](search.md)).
- `search_max_results` (`5000`) — matching lines `<leader>fg` lists.
- `connector_renderer` (`"auto"`) — connector gutters: `"auto"` draws anti-aliased image ribbons when the terminal supports Kitty graphics, else block characters; `"kitty"` / `"cells"` force one (see [multi-view.md](multi-view.md)).
- `kitty_cell_px` (`nil`) — `{ w, h }` cell size in pixels for the image ribbons when the terminal does not report its size.

## Highlight groups (defaults re-applied on `ColorScheme`)
- Diff: `DiffViewAdd`, `DiffViewAddText` (link `DiffAdd` / `DiffText`), `DiffViewDelete`, `DiffViewDeleteText` (link `DiffDelete`, and a stronger derived red).
- Connectors: `DiffViewConnectorAdd`, `DiffViewConnectorDelete`, `DiffViewConnectorChange` (block characters: band colour; image ribbons: edge line colour, fill from `DiffViewAdd` / `DiffViewDelete`). `DiffViewConnectorImage<id>` are internal (the foreground names an image id).
- Conflicts: `DiffViewOurs` (green), `DiffViewTheirs` (blue), `DiffViewBase` (dimmed), `DiffViewMarker`, `DiffViewActions` (the accept hint line).
- Tree: `DiffViewStatusStaged` (green), `DiffViewStatusUnstaged` (red), `DiffViewStatusUntracked` (red), `DiffViewStatusConflict`, `DiffViewDir`, `DiffViewOldPath` (dimmed `← old/path`), `DiffViewCount` (`+N −M`).
- Marks: `DiffViewMarked` (light green background derived from the colour scheme), `DiffViewMarkedPartial`.
- Sticky header: `DiffViewSticky` (background), `DiffViewStickySeparator` (last row, underlined), `DiffViewStickyPath` (folder names, link `Directory`), `DiffViewStickySlash` (the slashes: bold, the colour scheme's warning colour).
- Folder summary bars: `DiffViewBarAdd`, `DiffViewBarDelete`.
- History list: `DiffViewLogHash`, `DiffViewLogAuthor`, `DiffViewLogDate`, `DiffViewLogBranch`.
- Copy modal: `DiffViewModalSelected`.
- Help modal (`<leader>/`): `DiffViewHelpTitle`, `DiffViewHelpGroup`, `DiffViewHelpHere`, `DiffViewHelpKey`, `DiffViewHelpHint`.
- Panel titles: `DiffViewPanelNumber` (`[N]`); the title strip uses `WinBar` / `WinBarNC` and `WinSeparator` like winbars and window borders.
- `:dsingle` picker rows reuse the history list groups.
- Override any of them with `nvim_set_hl` after setup.

## Loader
- `lua/plugins/diff-view.lua`: `require("config.pack").add_local("diff-view")`, then `require("diff_view").setup({})`.
- `setup()` only defines the global commands and abbreviations and the highlight defaults; everything else loads on the first session.
- `codediff.nvim` is removed from `lua/plugins/gitsigns.lua` once diff-view is in place.

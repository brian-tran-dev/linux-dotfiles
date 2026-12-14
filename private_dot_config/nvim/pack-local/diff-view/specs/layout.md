# Layout

## Session tab
- Each session uses one tab page: side menu on the left, main area on the right.
- Side menu width: 35 columns by default (`side_width`), fixed (`winfixwidth`); open when a session starts.
- `<C-s>` toggles the side menu: hidden → open and focus; shown → close. The main area takes the freed width.
- Reopened, the side menu puts its cursor on what the main area shows (the file or folder in the tree, the commit in the history list) and keeps its earlier scroll position when that row is still in view. The tree may have been redrawn while hidden (refresh on focus, counts after an edit), and Neovim resets a hidden buffer's cursor to line 1 when its lines are replaced, so the row is set explicitly.

## Numbered panels
- Every panel's title starts with its number, e.g. `[1] Files`, `[2] src/app.ts`.
- The tree's title also counts the files listed in it once the list has loaded: `[1] Files (12)`, `[1] Conflicts (3)` (resolved ones included). It follows the list: `:dnow`, `:dsingle`, `:dcmp`, `:dwork` and refreshes update it. `History` has no count.
- `<leader>N` focuses panel N; `<leader>1` opens the side menu first if it is hidden.
- Numbers by session and view:
  - `:diffCommit` single: 1 Files, 2 diff.
  - `:diffCommit` multiple: 1 Files, 2 old (left), 3 new (right).
  - `:diffConflict` single: 1 Conflicts, 2 file.
  - `:diffConflict` multiple: 1 Conflicts, 2 ours, 3 result, 4 theirs.
  - `:diffLog` single: 1 History, 2 diff. Multiple: 1 History, 2 old, 3 new.
- Connector gutters (multi view) are not focusable and have no number.
- When the cursor is on a folder, the main area shows the folder summary as panel 2 in both view modes.

## Panel titles
- While every main-area title fits its panel, each panel shows it in its own one-row winbar. Should one be cut anyway (no room for more rows, another tab current), Neovim cuts the start of the title text, never the panel number (`%<` after `[N] `).
- When a title is wider than its panel, the main area gets a title strip instead: every title wraps over its own panel's columns, continuation rows indented under the title text, `[N]` first.
  - Breaks fall after spaces and slashes; `·`, `→` and `←` start a row rather than end one; a piece longer than a whole row is cut by characters.
  - The strip is as tall as the tallest title, at most `title_max_lines` rows (default 3). A title that still does not fit keeps its start and its end (the file name) and loses the middle (`…`).
  - Window separators are drawn through the strip so the columns read as one; the focused panel's title uses `WinBar`, the others `WinBarNC`, as winbars do.
  - It follows panel widths: resizing, `<C-s>`, `:dview` and the editor size re-flow it, and it goes away (back to winbars) as soon as everything fits again.
  - The side menu keeps its own winbar and its full height on the left; the strip spans the main area only. Opening the strip keeps the side menu's view (its first row and cursor): the split briefly takes rows from it, and Neovim would otherwise scroll it.
  - It cannot be focused: `<C-w>k`, a click or a jump into it goes straight back to the panel you came from.
- How it is built: a split above the main area (its rows push the panels down; its status line is its last row) with a non-focusable float drawn over both, because a split's status line belongs to the statusline plugin (lualine redraws it). The split is made at the top of the tab and the side menu is moved back to the full height on its left (`nvim_win_set_config`, no autocommands); panel widths are restored after each change. Both buffers are wiped with the session tab.

## `:dview single|multiple`
- Switches the main area between the single view ([single-view.md](single-view.md)) and the multi-panel view ([multi-view.md](multi-view.md), conflicts: [conflicts.md](conflicts.md)).
- Default: `single` (`default_view`). The chosen mode is kept for the session, across files and across `:diffToggle`.
- Switching keeps the current file, cursor line (mapped to the matching line on the other side) and any unsaved edits, because editable panes always use the real file buffer.

## Window and buffer settings
- Side menu and read-only panes: scratch buffers (`buftype=nofile`, no swap, no undo history, `nomodifiable`, `readonly`), `winfixbuf` so nothing else can be opened in them.
- Editable panes: your real file buffer, without `winfixbuf`, so LSP jumps (go to definition, etc.) keep working; picking a file in the tree brings the diff back.
- Session windows get their own `number`, `signcolumn`, `foldcolumn=0`, `nowrap` (multi view; soft wrap for `wrap_filetypes`, see [multi-view.md](multi-view.md)) and `cursorline` (side menu) as window-local options; your other windows are untouched.
- Diff panes set `vim.w.scrollbar = true`, so the scrollbar (pack-local/scrollbar) draws on them although their buffers are scratch buffers; the file tree and gutters get none.
- Diff panes set `vim.w.sticky_scroll = true` and `vim.w.sticky_scroll_models = { "folds", "indent" }`: sticky scope lines (pack-local/sticky-scroll) right below the pane's title, each pane on its own, scopes from treesitter folds on both sides (the old side's scratch buffer has no aerial symbols). Their floats are added to the pane's window-scoped highlight namespaces (`diffctl.scope`, again on `User StickyScrollFloats`), so a sticky line has the pane's syntax colours. `vim.w.sticky_scroll_plain = highlights.line_groups` (the diff, conflict, mark and cursor-mirror groups) keeps the diff colours off them: a sticky line is on the editor's background (user's choice).
- Closing the side menu never closes the tab's last window; floats (scrollbars, hovers) do not count as windows there.
- Folds are opened in diff panes so changes are never hidden.

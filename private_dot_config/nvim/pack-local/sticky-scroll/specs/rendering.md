# Rendering

## Floats
- One float per sticky line: one row high, as wide as the window, at its top-left on the first text row (`relative="win"` rows start below a winbar, so row 0 is right under it), `zindex` 9 (under the scrollbar's 10 and every other float's 50), not focusable, `mouse=false` (clicks are read with `getmousepos()`, see behavior.md "Mouse"), opened with `noautocmd`.
- Each float shows the window's buffer itself, scrolled to its line: the text is highlighted exactly as in the window (treesitter, LSP semantic tokens, conceal, md-render, indent guides, inline virtual text).
- `foldenable` off (a float would take over the window's folds), `wrap` off, `virtualedit=all` so the float can start past the end of a short line, `concealcursor=nvic` (the float's cursor sits on its line), `conceallevel` as the window's, `scrolloff` / `sidescrolloff` 0, no sign column, no winbar.
- Horizontal scroll follows the window's (`leftcol`), unless the window wraps.
- Floats are reused (moved, re-pointed); a window closing closes its floats first (Neovim 0.12 crashes drawing a float tied to a closed window). A float closed by someone else (`:only`, `:fclose!`) is opened again.

## Gutter
- The float's whole column before the text is its `statuscolumn`, set as fixed text per line (numbers off: Neovim still draws it, as wide as its text). Then the icon.
- First as wide as the window's gutter (`textoff`): its line number right-aligned with a space after, as Neovim draws the number column, when the window shows numbers; else blank.
- Relative numbers (`relativenumber`): the distance to the cursor line, as the window shows it (VS Code's relative mode).
- A window with its own `statuscolumn` (diff-view's single view shows old and new numbers): the window's column evaluated for that line (`nvim_eval_statusline` with `use_statuscol_lnum`), with its colours, padded to the window's width.

## Icons
- Before the text, the icon of the line's kind (`icons = true`, the default): aerial's icon for it (`require("aerial.config").get_icon`; lspkind's codicons in this config), in aerial's colour for it (`Aerial<Kind>Icon`), as the statusline breadcrumb shows them, with a space each side on a background of their own (`StickyScrollIconBackground`), then a space on the line's background. Not VS Code's (its sticky lines have no icons). This config turns them off (`icons = false`, user's choice 2026-12-15: a bolder font instead, see "Colours").
- The kind: from aerial's symbol (outline model); from the fold's treesitter node type (folds model: functions, methods, classes, structs, interfaces, enums, modules, tables / objects, arrays, markdown sections as aerial's heading kind, control flow such as `if` / `for` / `while` as `Keyword`); none for indentation scopes and other blocks (codicon symbol-misc, `StickyScrollIcon`).
- Before aerial has loaded its config (it loads on first use), the same codicons from the plugin's own table; a kind with no `Aerial<Kind>Icon` group uses `StickyScrollIcon`.
- One icon column for all the window's sticky lines: as wide as the widest icon, its two spaces and the one after, so their texts start in one column. The texts sit that many cells (4 for codicons) right of the same text in the window.
- A click on the icon acts as one on the line number.

## Colours
- `StickyScroll`: the sticky lines' background, text and gutter (links `Normal`): the editor's, as VS Code's `editorStickyScroll.background`. Deviation: no shadow under the last line (user's choice). It is the float's base group, so its attributes go on every cell: this config sets `{ bold = true }` (no colours: the editor's then), so the lines, numbers and syntax-coloured text alike, are bold.
- A line's own highlights stay over it, as in the window (syntax, search matches), except the groups in `vim.w[win].sticky_scroll_plain` (a list of group names), which the floats draw without colours (mapped to the empty `StickyScrollPlain` in their `winhighlight`). diff-view lists its diff, conflict and mark colours there: a diff line's sticky line is on the editor's background like any other (user's choice, 2026-12-15: only the icons have a background of their own; a background for the whole sticky line, tried 2026-12-14, was dropped).
- A float is redrawn when its `winhighlight` changes (hover, `w:sticky_scroll_plain`): Neovim does not redraw it for that alone.
- `StickyScrollLineNumber` (links `LineNr`): its colour; the background is the float's (Neovim combines the column's groups with it).
- `StickyScrollIconBackground` (links `NormalFloat`): the icons' background. `StickyScrollIcon` (links `Comment`): the colour of icons with no `Aerial<Kind>Icon`.
- A statuscolumn group can't take one group's colour on another's background, so the plugin makes `StickyScrollIcon<Kind>` (`StickyScrollIconOther` for `StickyScrollIcon`) from the two, for each colour in use; again on `ColorScheme`, and once more after the other `ColorScheme` handlers ran (one that sets the background, like this config's).
- `StickyScrollHover` (links `CursorLine`): the line under the mouse (VS Code's `editorStickyScrollHover`).
- All `default` links: a theme or the user can set them.

## Events and cost
- `WinScrolled` (the windows in `v:event`), `WinResized`, `BufWinEnter` / `WinEnter` / `WinNew` / `TabEnter` / `FileType` / `VimResized`, `OptionSet` (not while the plugin sets options itself), `SafeState` when the current view's first or last line changed without a scroll (a fold opened or closed), `ColorScheme`, `TextChanged(I)` debounced 150 ms, aerial's symbols.
- `CursorMoved(I)`: only the cursor rule (and relative numbers), no redraw unless the view moved.
- A redraw: candidates from the cached tree (binary search per level), row positions with `nvim_win_text_height`, floats touched only where something changed. Measured 2026-12-14 at load 9: 0.1-0.3 ms per scroll (100k-line indentation, 10k-line treesitter folds, wrapped or not); `tests/test_perf.lua` keeps budgets of 2-3 ms. All in Lua: nothing here is heavy enough for the Rust rule.
- No caches on disk, no logs, no processes.

## For other plugins
- `require("sticky_scroll").floats(win)`: the float windows showing `win`'s sticky lines (`0` / nil: the current window), top to bottom.
- `User StickyScrollFloats` (`data.win`): fired when that list changed (floats opened, closed or replaced). diff-view uses both to add the floats to its window-scoped highlight namespaces.

# Rendering

## Floats
- One float per sticky line: one row high, as wide as the window, at its top-left on the first text row (`relative="win"` rows start below a winbar, so row 0 is right under it), `zindex` 9 (under the scrollbar's 10 and every other float's 50), not focusable, `mouse=false` (clicks are read with `getmousepos()`, see behavior.md "Mouse"), opened with `noautocmd`.
- Each float shows the window's buffer itself, scrolled to its line: the text is highlighted exactly as in the window (treesitter, LSP semantic tokens, conceal, md-render, indent guides, inline virtual text).
- `foldenable` off (a float would take over the window's folds), `wrap` off, `virtualedit=all` so the float can start past the end of a short line, `concealcursor=nvic` (the float's cursor sits on its line), `conceallevel` as the window's, `scrolloff` / `sidescrolloff` 0, no sign column, no winbar.
- Horizontal scroll follows the window's (`leftcol`), unless the window wraps.
- Floats are reused (moved, re-pointed); a window closing closes its floats first (Neovim 0.12 crashes drawing a float tied to a closed window). A float closed by someone else (`:only`, `:fclose!`) is opened again.

## Gutter
- As wide as the window's (`textoff`): its line numbers when the window shows numbers (`number`, with `numberwidth` so the digits line up; a gutter wider than 20 is padded with a fold column), else blank.
- Relative numbers (`relativenumber`): the distance to the cursor line, as the window shows it (VS Code's relative mode), via a one-line `statuscolumn`.
- A window with its own `statuscolumn` (diff-view's single view shows old and new numbers): the window's column evaluated for that line (`nvim_eval_statusline` with `use_statuscol_lnum`), with its colours, set on the float as fixed text, padded to the window's width.

## Colours
- `StickyScroll` (text background, links `Normal`: VS Code's `editorStickyScroll.background` is the editor's), `StickyScrollLineNumber` (links `LineNr`).
- The last sticky line has VS Code's shadow under it, as an underline the width of the window (text and gutter): `StickyScrollShadow`'s foreground, `#000000` on dark backgrounds, `#dddddd` on light (VS Code's `scrollbar.shadow`). `StickyScrollBottom` / `StickyScrollLineNumberBottom` / `StickyScrollHoverBottom` are copies of the groups above plus the underline: made again on `ColorScheme` and whenever a source group changed (checked before each draw; a config sets `LineNr` after the plugins load, without a `ColorScheme`).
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

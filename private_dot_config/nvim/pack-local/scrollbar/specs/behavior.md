# Behavior

## Where
- Every normal file window (`buftype` empty or `help`) gets a bar, and every window that sets `vim.w.scrollbar = true` (diff-view sets it on its diff panes, whose buffers are scratch buffers).
- No bar in floats, terminals, pickers, prompt / quickfix / other special buffers, the diff-view file tree, or filetypes in `exclude_filetypes` (dashboards). `vim.w.scrollbar = false` or `vim.b.scrollbar = false` turns it off for one window or buffer.
- No bar in windows lower than `min_height` rows or narrower than `min_width` columns.
- The bar is a one-column float over the window's last text column, from the first text row (under a winbar) to the last. It moves and resizes with its window.

## When
- Always shown, like VS Code's overview ruler (its border, the marks and the cursor), even when everything fits. The slider shows whenever the view can scroll: any file of two rows or more, since the last line can scroll to the top.
- The slider stays visible (VS Code hides it half a second after scrolling when the pointer is away from the editor; no fading here).
- Visual only: the float is not focusable and takes no mouse input (`mouse = false`), so clicks and scrolling go to the window under it. `:windo` and `<C-w>w` skip it.

## Lifecycle
- One bar per window, created on first need, closed with its window (`WinClosed`). A bar closed by someone else (`:only`, `:fclose`) is drawn again.
- A float must never outlive the window it is tied to: Neovim 0.12 crashes drawing such a float (tested after every test in `tests/test_scrollbar.lua`).
- Windows in other tabs keep their bars; they are brought up to date when their tab is entered.
- Other code that counts windows sees the bars as floats (`relative ~= ""`): diff-view's "last window" check counts normal windows only.

## Commands and keys
- `:ScrollbarToggle` and `<leader>ts`: hide every bar / show them again.
- `:ScrollbarInfo`: on or off, how many bars are shown, and the renderer (Kitty images, or block characters with the reason).

## Options
- `enabled` (true): start shown.
- `renderer` ("auto"): `"auto"` uses Kitty images when the terminal supports them (detected once, shared with diff-view), `"kitty"` trusts the terminal without asking, `"cells"` always uses block characters.
- `kitty_cell_px` (nil): cell size `{ w, h }` in pixels when the terminal does not report one.
- `marks` ({ diagnostics, git, search, cursor } all true): which marks to show.
- `exclude_filetypes`: alpha, dashboard, snacks_dashboard, ministarter, starter.
- `min_height` (4), `min_width` (12): smaller windows get no bar.
- `max_fps` (30): image redraws per second at most; block characters redraw at once.

## Tests
- `tests/test_scrollbar.lua`: VS Code's slider maths and scroll height, lanes and paint order, the image raster (background, lanes, minimum mark height, cursor, half-strength border, slider on top), the cell layout, bar placement (last column, under a winbar, opaque, not focusable), the slider following the view and reaching the bottom only past the end, whole rows on Neovide's right edge (half rows inside the screen), a one-line file (ruler, no slider) growing a slider, folds counting one row, exclusions and the opt-in, closing with its window, re-created after `:only`, `:q` in a tab, diagnostics (one per line and severity, no hints) / search / `:nohlsearch` marks, smartcase, capped and sliced search, toggle, the image renderer (the image on every row, alternating ids, nothing re-sent when unchanged, images deleted), and the composed screen through a UI client (`tests/lib/screen.lua`): the cursor line under the slider, the slider's colour mixed over the background, its half-row end, the border line down to the last row.
- `tests/test_perf.lua`: time budgets for the hot paths, with and without `wrap` (see geometry.md).

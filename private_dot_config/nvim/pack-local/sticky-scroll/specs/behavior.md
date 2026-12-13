# Behavior

## Which lines stick
- VS Code's rules (stickyScrollProvider / stickyScrollController), in screen rows instead of pixels.
- Candidates: walking the scope tree depth first, the children overlapping the view (from the last child starting at or before the top line to the last one starting at or before the bottom line). A child is a candidate when it has at least three lines, touches the view, is not on its parent's first line, and ends at most one line past the end of the buffer. Its sticky slot is its depth.
- A candidate at slot `d` sticks when its first line's top is above row `d` of the window and its last line before the scope's end reaches below row `d`. Slots fill in order; at most `max_lines`.
- So a scope shows while you are inside it, and goes when its closing line comes up to its slot (VS Code pushes it up a few pixels at a time; here it goes away in one step: whole rows only).
- At most `max_lines` (5, VS Code's `maxLineCount`) and a quarter of the window's height, rounded (VS Code's rule): an 8-row window has 2, a 24-row one 5.
- Rows are counted as drawn: a closed fold is one row, wrapped lines their rows, virtual lines above a line (git-lens blame) their rows; a top line scrolled into (`smoothscroll`) or with hidden virtual lines above it counts from what is shown.
- Scopes inside a closed fold are hidden (VS Code's filterHiddenRanges).

## The cursor
- The cursor is never left under the sticky lines (the text there is covered).
- The view moved down without the cursor, dragging it along, or with it (wheel, CTRL-E, CTRL-D, neoscroll's `<C-j>`): the cursor moves down below the sticky lines (`gj`), so scrolling never gets stuck.
- Anything else that puts it there (`k`, a jump, `H`, a click, the sticky lines growing): the view scrolls up just enough (`CTRL-Y`), the cursor stays on its line.
- `zt` / `z<CR>`: the line goes right below the sticky lines, the cursor stays on it (the last typed keys are watched with `vim.on_key` for this; nothing else is read from them).
- In insert mode the view always scrolls instead of moving the cursor.
- Repeated up to 6 times, as the sticky lines change with the view.
- Deviation: VS Code keeps the cursor away with `cursorSurroundingLines`-style padding (5 lines); this config has `scrolloff=0`, so only the rows actually covered count.

## Which windows
- Normal (not floating) windows with a file or help buffer (`buftype` "" or "help").
- Not: floats, terminals, `nofile` buffers (pickers, trees, diff-view's scratch buffers), the dashboards in `exclude_filetypes`, diff-view's diff panes (they set `w:sticky_scroll = false`: the panes' bands and synced scrolling line up their top rows).
- `vim.w[win].sticky_scroll = false` or `vim.b[buf].sticky_scroll = false` turns it off for one window or buffer; `vim.w[win].sticky_scroll = true` turns it on for a normal window that would not get it.
- Windows of other tabs are drawn when their tab is entered.

## Jump to a sticky line
- `<leader>gs` (`require("sticky_scroll").focus()`, VS Code's Focus Sticky Scroll, keyboard only): the last sticky line is highlighted (`StickyScrollFocus`); `k` / `j` (or the arrows) move, `<CR>` jumps there (a jumplist entry, the cursor on the first non-blank), anything else leaves.

## Commands, keys, options
- `:StickyScrollToggle` / `<leader>th`: off everywhere, or on again.
- `:StickyScrollInfo`: on or off, and for the current window the lines shown and the model they came from.
- `require("sticky_scroll").setup({ enabled = true, max_lines = 5, models = { "outline", "folds", "indent" }, exclude_filetypes = { "alpha", "dashboard", "snacks_dashboard", "ministarter", "starter" } })`.

## Not copied from VS Code
- The mouse (hover highlight, clicking a line, Ctrl+hover definitions).
- The partial push of the last line by pixels (whole rows here).
- Sticky lines in diff views.
- The `scrollWithEditor` option (sticky lines always follow horizontal scrolling).

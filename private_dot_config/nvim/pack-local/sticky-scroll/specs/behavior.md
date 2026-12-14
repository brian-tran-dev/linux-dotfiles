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
- Not: floats, terminals, `nofile` buffers (pickers, trees, scratch buffers), the dashboards in `exclude_filetypes`.
- diff-view's diff panes do get them (`w:sticky_scroll = true`, though their buffers are scratch buffers): below the pane's title, each pane on its own (the two sides of a side-by-side diff can show different lines, as their scopes differ). The floats take the pane's syntax colours (diff-view scopes its window namespaces to them too), not its diff colours (`w:sticky_scroll_plain`, rendering.md "Colours").
- `vim.w[win].sticky_scroll = false` or `vim.b[buf].sticky_scroll = false` turns it off for one window or buffer; `vim.w[win].sticky_scroll = true` turns it on for a normal window that would not get it.
- `vim.w[win].sticky_scroll_models` sets the model order for one window (diff-view: `{ "folds", "indent" }`, so both sides of a diff use the same kind of scopes; aerial has no symbols for the old side's scratch buffer).
- `vim.w[win].sticky_scroll_plain`: highlight groups drawn without their colours on that window's sticky lines (diff-view: its diff colours; rendering.md "Colours").
- Windows of other tabs are drawn when their tab is entered.

## Jump to a sticky line
- `<leader>gh` (`require("sticky_scroll").focus()`): no sticky lines, nothing happens; one, the cursor goes there at once; several, a picker (`vim.ui.select`, snacks in this config) asks which, listing them top to bottom with their line numbers and icons, indented by depth. Cancelling leaves the cursor where it was.
- Deviation: VS Code's Focus Sticky Scroll highlights the lines themselves and moves with the arrows; a picker was asked for instead.
- A jump leaves a jumplist entry and puts the cursor on the line's first non-blank. A line above the view comes in right below the sticky lines (VS Code reveals it with the least scroll; Neovim alone would centre a far one).

## Mouse
- VS Code's rules (stickyScrollController), for clicks on a sticky line:
  - Left click on the text: the cursor goes to the clicked character of that line.
  - Left click on the line numbers or the icon: the line's first non-blank (VS Code: column 1).
  - Shift+click: the scope's last line before its end (VS Code's `_endLineNumbers`), centred if it was out of view.
  - Ctrl+click: to the clicked character, then go to definition (`CTRL-]`, the window's `tagfunc`: LSP here); an error is shown as one line.
- Other buttons, double clicks, drags and releases that start on a sticky line are swallowed (VS Code: the sticky widget eats them), so the text under it is not touched.
- Works in normal, insert, replace, visual and select mode (visual is left first); not in the command line or terminal mode.
- Hover (VS Code's editorStickyScrollHover): the line under the mouse gets `StickyScrollHover`. Only when 'mousemoveevent' is on (it is off by default and in this config: Neovim then gets no mouse moves).
- How: `vim.on_key` sees the mouse key, `getmousepos()` says where (the floats are not focusable and do not take the mouse, so it reports the window under them); a key on a sticky line is discarded (on_key returns ""). Mouse keys elsewhere pass through untouched.

## Commands, keys, options
- `:StickyScrollToggle` / `<leader>th`: off everywhere, or on again.
- `:StickyScrollInfo`: on or off, and for the current window the lines shown and the model they came from.
- `require("sticky_scroll").setup({ enabled = true, max_lines = 5, models = { "outline", "folds", "indent" }, exclude_filetypes = { "alpha", "dashboard", "snacks_dashboard", "ministarter", "starter" }, icons = true })`.

## Not copied from VS Code
- Ctrl+hover underlining of definitions (only the Ctrl+click jump).
- The shadow under the last line (rendering.md "Colours").
- Added: an icon for each line's kind, on a background of its own (rendering.md "Icons"); off in this config, which makes the lines bold instead.
- The partial push of the last line by pixels (whole rows here).
- The `scrollWithEditor` option (sticky lines always follow horizontal scrolling).
- The keyboard focus mode (a picker instead, see "Jump to a sticky line").

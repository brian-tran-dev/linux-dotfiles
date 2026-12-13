# Scrollbar

pack-local/scrollbar (own plugin; details: [../pack-local/scrollbar/specs/index.md](../pack-local/scrollbar/specs/index.md)).

## What it shows
- VS Code's vertical scrollbar, without the mouse, on the right edge of every file window and every diff-view diff pane: the overview ruler (a faint border line; git changes in the left lane, search matches in the centre, errors / warnings / infos on the right; the cursor as a thin line across) with the see-through gray slider over it.
- Same maths as VS Code: the view can scroll until the last line is at the top, so the slider shows for any file of two lines or more, reaches the bottom only then, and is at least 20 VS Code pixels (one row in block characters). Marks sit against that scroll height, so a short file's marks are in the upper part.
- Positions are screen rows as drawn: closed folds, wrapped lines and virtual lines (git-lens blame) all count.
- Visual only: no clicking or dragging; the mouse goes to the text under it. The slider stays visible (no fading after scrolling, unlike VS Code).
- Not in floats, terminals, pickers, the diff-view file tree or dashboards.

## How it looks
- In Kitty / Ghostty / herdr (and tmux with passthrough): a Kitty graphics image, painted as VS Code paints it (the cell is its 14-pixel scrollbar).
- Off in Neovide (`enabled = not vim.g.neovide` in `lua/plugins/scrollbar.lua`); `<leader>ts` turns it on there for the session.
- Elsewhere (Neovide when turned on, terminals without Kitty graphics): block characters with the colours mixed the same way — `▏` border, the slider to half a row, `▍` / `┃` / `▋` marks by lane, `━` cursor.
- In Neovide the bar on the screen's right edge moves its slider by whole rows: Neovide stretches each row's last colour into the leftover strip at the window edge, so a half row there made the slider look like two bars.
- The bar covers the window's last text column (the `»` marker there is hidden).
- Colours: the theme's hues (`Diagnostic*`, `GitSigns*`, `Search`, the cursor) at VS Code's opacity; the slider and border are VS Code's own grays. Override with the `Scrollbar*` highlight groups (`ScrollbarThumb`, `ScrollbarBorder`, `ScrollbarError`, …).
- Not copied from VS Code: the minimap, the horizontal scrollbar, the shadow under the top edge, the slider's fade-out.

## Keys and commands
- `<leader>ts` / `:ScrollbarToggle`: hide or show the bars.
- `:ScrollbarInfo`: whether it is on, how many bars are shown, and which renderer (and why).

## Config
- `lua/plugins/scrollbar.lua`: `require("scrollbar").setup({ enabled = true, renderer = "auto" })`. Options: `renderer` ("auto" / "kitty" / "cells"), `kitty_cell_px`, `marks`, `exclude_filetypes`, `min_height`, `min_width`, `max_fps`.

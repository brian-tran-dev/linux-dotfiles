# Scrollbar

pack-local/scrollbar (own plugin; details: [../pack-local/scrollbar/specs/index.md](../pack-local/scrollbar/specs/index.md)).

## What it shows
- A bar on the right edge of every file window and every diff-view diff pane, while the text does not fit: a thumb for the part in view, and marks for diagnostics (error / warn / info / hint), git changes (gitsigns hunks), search matches while highlighted, and the cursor.
- Positions are screen rows as drawn: closed folds, wrapped lines and virtual lines (git-lens blame) all count.
- Visual only: no clicking or dragging; the mouse goes to the text under it. Always visible (no fading), hidden when everything fits.
- Not in floats, terminals, pickers, the diff-view file tree or dashboards.

## How it looks
- A track from top to bottom with the thumb moving inside it. Marks are small ticks along the track's edges: git changes on the left, diagnostics and search matches on the right; the cursor is a short line across the thumb.
- In Kitty / Ghostty / herdr (and tmux with passthrough): drawn as a Kitty graphics image (rounded track and thumb, exact mark positions).
- Elsewhere (Neovide, terminals without Kitty graphics): block characters — the thumb in whole cells to half a row, ticks as `▏` / `▕`.
- The bar covers the window's last text column (the `»` marker there is hidden while the bar shows).
- Colours follow the theme (`PmenuSbar` track, `PmenuThumb` thumb, `Diagnostic*`, `GitSigns*`, `Search`, `CursorLineNr`); override with the `Scrollbar*` highlight groups.

## Keys and commands
- `<leader>ts` / `:ScrollbarToggle`: hide or show the bars.
- `:ScrollbarInfo`: whether it is on, how many bars are shown, and which renderer (and why).

## Config
- `lua/plugins/scrollbar.lua`: `require("scrollbar").setup({ enabled = true, renderer = "auto" })`. Options: `renderer` ("auto" / "kitty" / "cells"), `kitty_cell_px`, `marks`, `exclude_filetypes`, `min_height`, `min_width`, `max_fps`.

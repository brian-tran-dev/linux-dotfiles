# Rendering

## The look
- A track from the top of the window's text to the bottom, and the thumb inside it moving up and down (the classic scrollbar). The bar covers the window's last text column on every row while it is shown.
- Marks are small ticks along the track's edges, beside the thumb, so the thumb stays the main thing: git changes on the left edge, diagnostics and search matches on the right edge (error over warn over search over info over hint). The cursor is a short line across the thumb.

## The float
- One column wide. Every cell is drawn with a highlight group that has `blend = 0`, so its colours (and an image id in a placeholder's colour) stay exact; the float itself has `winblend = 100`, so a cell left without a highlight would show the text below rather than a block of background.
- `focusable = false`, `mouse = false`, `zindex = 10` (under other floats), `style = "minimal"`.

## Images (Kitty graphics)
- When the terminal supports Kitty graphics (Kitty, Ghostty, herdr inside them; tmux with passthrough), the bar is one RGBA image the size of the bar in pixels, shown through Unicode placeholders (the transport is shared with diff-view: `pack_local.kitty`, core/specs/kitty.md).
- Across the cell: a small margin, then the track (rounded at its ends), the thumb inside it with a gap on each side (rounded, at least as tall as it is wide), and the ticks in those gaps. Marks sit at their exact pixel rows, at least a sixth of a row tall; all edges are anti-aliased.
- One frame is drawn in under 1 ms for a 50-row bar of 21x64 px cells (rows of the track and of the thumb's straight part are painted once and copied).
- Two image ids per bar, alternating: the cells switch to a new image only after it is sent, so there is no flicker. Nothing is sent when the frame did not change (same thumb, marks, cursor row, cell size, colours).
- At most `max_fps` images a second (30): a burst of scroll events draws the latest view at the end of the frame.
- Images are deleted when a bar goes, on toggle off and when Neovim exits. Images go to the attached terminal only (temp file or inline), nothing else.
- The cell size is re-read on `VimResized` / `FocusGained`, and once a second while Neovim has focus and images are in use (core; stops while the bars are toggled off), so a font change redraws at the new size.

## Block characters
- Anywhere else (no image support, Neovide, `renderer = "cells"`), or if sending an image fails.
- The same picture in whole cells: the track's colour behind every cell, the thumb filling cells to half a row (`█`, `▀` upper half, `▄` lower half).
- A mark is a thin tick on the cell's edge: `▏` (left) for git changes, `▕` (right) for diagnostics and search matches, with the track or thumb colour behind it. One kind per row: error, warn, search, deleted, changed, added, info, hint, cursor; the cursor (a row with no other mark) is `━` across the thumb.
- Nothing is rewritten when no row changed; highlights only for the rows that did.

## Colours
- Groups (foreground is the colour): `ScrollbarTrack` (default: `PmenuSbar`'s background), `ScrollbarThumb` (default: `PmenuThumb`'s background), `ScrollbarError` / `Warn` / `Info` / `Hint` (`Diagnostic*`), `ScrollbarGitAdd` / `GitChange` / `GitDelete` (`GitSigns*`, else `Added` / `Changed` / `Removed`), `ScrollbarSearch` (`Search`'s background), `ScrollbarCursor` (`CursorLineNr`). The float's own background is `ScrollbarFloat` (`Normal`).
- Defaults are set only where neither the user nor the colour scheme set the group; they are read again on `ColorScheme`.

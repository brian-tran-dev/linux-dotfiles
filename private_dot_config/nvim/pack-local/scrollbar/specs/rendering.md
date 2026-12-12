# Rendering

## The float
- One column wide, `winblend = 100`: rows with nothing drawn show the text under them (the `»` marker of a long line included). Drawn cells use highlight groups with `blend = 0`, so their colours (and an image id in a placeholder's colour) stay exact; without it the colours would be blended away.
- `focusable = false`, `mouse = false`, `zindex = 10` (under other floats), `style = "minimal"`.

## Images (Kitty graphics)
- When the terminal supports Kitty graphics (Kitty, Ghostty, herdr inside them; tmux with passthrough), the bar is one RGBA image the size of the bar in pixels, shown through Unicode placeholders (the transport is shared with diff-view: `pack_local.kitty`, core/specs/kitty.md).
- Lanes across the cell: git changes on the left, diagnostics and search matches in the middle (error over warn over search over info over hint), a thin rounded thumb on the right; the cursor is a short line across them. Marks sit at their exact pixel rows, at least a few pixels tall; the thumb's ends are anti-aliased.
- Placeholders only on rows the image draws on; other rows stay blank and see-through.
- Two image ids per bar, alternating: the cells switch to a new image only after it is sent, so there is no flicker. Nothing is sent when the frame did not change (same thumb, marks, cursor row, cell size, colours).
- At most `max_fps` images a second (30): a burst of scroll events draws the latest view at the end of the frame.
- Images are deleted when a bar goes, on toggle off and when Neovim exits. Images go to the attached terminal only (temp file or inline), nothing else.
- The cell size is re-read on `VimResized` / `FocusGained`, and once a second while Neovim has focus and images are in use (core; stops while the bars are toggled off), so a font change redraws at the new size.

## Block characters
- Anywhere else (no image support, Neovide, `renderer = "cells"`), or if sending an image fails.
- The thumb fills the right half of a cell, to half a row: `▐`, `▝` (upper half), `▗` (lower half).
- A mark fills the left half (`▌`); one kind per row: error, warn, search, deleted, changed, added, info, hint, cursor. Beside the thumb it keeps the thumb's colour as its background.
- Nothing is rewritten when no row changed; highlights only for the rows that did.

## Colours
- Groups (foreground is the colour): `ScrollbarThumb` (default: `PmenuThumb`'s background), `ScrollbarError` / `Warn` / `Info` / `Hint` (`Diagnostic*`), `ScrollbarGitAdd` / `GitChange` / `GitDelete` (`GitSigns*`, else `Added` / `Changed` / `Removed`), `ScrollbarSearch` (`Search`'s background), `ScrollbarCursor` (`CursorLineNr`), `ScrollbarTrack` (`Normal`).
- Defaults are set only where neither the user nor the colour scheme set the group; they are read again on `ColorScheme`.

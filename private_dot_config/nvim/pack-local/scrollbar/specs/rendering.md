# Rendering

## The look: VS Code's
VS Code's vertical scrollbar, read from its source (`decorationsOverviewRuler.ts`, `scrollbarState.ts`, `viewLayout.ts`, the default colours), without the mouse:
- The overview ruler, always there: the editor's background, a faint 1-pixel border along its left edge (and its top), and the marks in three lanes — git changes on the left, search matches in the centre, diagnostics on the right; the cursor is a thin line across all three.
- The slider over it: a see-through gray rectangle the full width of the bar, its size and movement as geometry.md "The slider". The marks show through it.
- Marks and the cursor are placed against the scroll height (the text plus a view, less a row: the last line can scroll to the top), so in a short file they sit in the upper part of the bar, as in VS Code.
- Not copied: the slider fading out half a second after scrolling when the pointer is away (it stays visible), the mouse (hover colours, clicks, drags), the minimap, the horizontal scrollbar and the shadow under the top edge when scrolled.
- The bar covers the window's last text column on every row (VS Code keeps a column for it; Neovim has no such margin).

## The float
- One column wide, opaque (`winblend = 0`). Every cell has a highlight group with `blend = 0`, so its colours (and an image id in a placeholder's colour) stay exact even under a global 'winblend'.
- `focusable = false`, `mouse = false`, `zindex = 10` (under other floats), `style = "minimal"`.

## Images (Kitty graphics)
- When the terminal supports Kitty graphics (Kitty, Ghostty, herdr inside them; tmux with passthrough), the bar is one RGBA image the size of the bar in pixels, shown through Unicode placeholders (the transport is shared with diff-view: `pack_local.kitty`, core/specs/kitty.md).
- The cell is VS Code's 14-pixel scrollbar: one VS Code pixel is cell width / 14 image pixels (1.5 for a 21-pixel cell).
- Painted as VS Code paints its canvas: the background; the marks kind by kind (z-index, then colour: git, info and search, warn, error), each kind's touching marks merged, each at least 6 VS Code pixels tall (centred on its place, kept inside); the cursor, 2 VS Code pixels, centred on its line's top; the border, a 1-pixel stroke on the left and top edges, half outside the canvas (so half strength); the slider over all, from the left edge to the right.
- Lanes: after the 1-pixel border, left and right a third each (rounded down), the centre the rest (21 px: 6, 8, 6).
- A normal frame is drawn in about 0.05 ms, 1000 marks under a big slider in about 1 ms, for a 50-row bar of 21x64 px cells (whole rows that come out alike are copied; one buffer is kept between frames).
- Two image ids per bar, alternating: the cells switch to a new image only after it is sent, so there is no flicker. Nothing is sent when the frame did not change (same slider, marks, cursor pixel row, scroll height, cell size, colours).
- At most `max_fps` images a second (30): a burst of scroll events draws the latest view at the end of the frame.
- Images are deleted when a bar goes, on toggle off and when Neovim exits. Images go to the attached terminal only (temp file or inline), nothing else.
- The cell size is re-read on `VimResized` / `FocusGained`, and once a second while Neovim has focus and images are in use (core; stops while the bars are toggled off), so a font change redraws at the new size.

## Block characters
- Anywhere else (no image support, Neovide, `renderer = "cells"`), or if sending an image fails.
- The same picture in whole cells, colours mixed in Lua as VS Code paints them (a terminal cell has no transparency): marks over the background, the slider over both.
- A plain row is `▏` (the border line) on the background; a slider row `▏` on the slider's colour; where the slider ends mid-row, `▀` / `▄`. The slider uses the same maths in half rows, at least a row.
- Neovide paints the strip between the last column and its window's right edge (less than a cell) with each row's last background colour. A half row would end there half a row off, and the slider would show as two bars side by side. So in Neovide a bar on the screen's right edge moves its slider by whole rows (the same maths in rows, at least one); bars inside the screen keep half rows.
- A mark row shows the mark VS Code paints last there, in its lane: `▍` git changes (left), `┃` search matches (centre), `▋` reversed for diagnostics (the right part in the mark's colour). The cursor is `━` on a row without a mark.
- Nothing is rewritten when no row changed; highlights only for the rows that did. A private group per colour pair (`ScrollbarCell…`), made again after a colour scheme change.

## Colours
- VS Code's parts, each a group (foreground is the colour) with VS Code's opacity:

| Group | Default | Opacity (VS Code) |
|---|---|---|
| `ScrollbarThumb` | `#797979` (light themes `#646464`), VS Code's | 40% |
| `ScrollbarBorder` | `#7f7f7f`, VS Code's | 30%, drawn at half strength |
| `ScrollbarError` / `Warn` / `Info` | `DiagnosticError` / `Warn` / `Info` | 70% / 100% / 100% |
| `ScrollbarGitAdd` / `GitChange` / `GitDelete` | `GitSigns*`, else `Added` / `Changed` / `Removed` | 60% |
| `ScrollbarSearch` | `Search`'s background | 49% |
| `ScrollbarCursor` | `Cursor`'s background (a GUI's cursor), else `Normal`'s text | 70% |

- The background is `ScrollbarFloat` (`Normal`); without one (a see-through terminal) the image leaves it see-through and block characters mix with a dark or light gray by 'background'.
- Hints get no mark (VS Code's ruler gives them no colour).
- Defaults are set only where neither the user nor the colour scheme set the group; they are read again on `ColorScheme`.

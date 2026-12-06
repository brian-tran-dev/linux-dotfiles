# Multi-panel view (JetBrains style)

## What you see
- Left pane: old version (read-only scratch buffer, syntax highlighted). Right pane: new version.
- Between them a narrow connector gutter (5 columns, not focusable) joins each changed block on the left to its block on the right with a filled band; added, deleted and changed blocks use different colours (`DiffViewConnectorAdd`, `…Delete`, `…Change`).
- Each document keeps its natural shape and real line numbers: no filler lines are inserted. A deletion is a thin band from the deleted lines to the point where they were removed on the other side (and the reverse for additions).
- Line backgrounds and word highlights as in the single view, on both sides.
- Panes use `nowrap`.

## Editing
- The right pane is your real file buffer when the new side is the working tree, so you can edit it with LSP; the diff and connectors update after edits (debounced 120 ms).
- Otherwise both panes are read-only scratch buffers.

## Synced scrolling
- Scrolling either pane scrolls the other so corresponding lines stay level at the middle of the window: in unchanged regions the offset between sides is constant; inside a changed block the other side moves proportionally across the block.
- The mapping is a sorted array of block boundaries; each scroll does one binary search (O(log blocks)).
- Horizontal scrolling is mirrored between the panes.
- The cursor line is mirrored as a highlighted line on the other side.

## Connector drawing
- Each band's top and bottom edge follow an S-curve (`3t² − 2t³`) from the left rows to the right rows across the gutter width.
- Drawn with cell characters: full blocks for the band body, upper/lower half blocks for half-row precision at the edges.
- Only blocks visible in either pane are drawn; work per redraw is O(gutter width × visible rows).
- Blocks partly scrolled out are clipped at the window edge.

## Navigation
- `<leader>j` / `<leader>k` in either pane: next / previous changed block, both panes follow; "No more changes" at the ends.
- Panels: `<leader>2` old, `<leader>3` new.

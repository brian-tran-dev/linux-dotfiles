# Multi-panel view (JetBrains style)

## What you see
- Left pane: old version (read-only scratch buffer, syntax highlighted). Right pane: new version.
- Between them a narrow connector gutter (5 columns, not focusable) joins each changed block on the left to its block on the right with a filled band; added, deleted and changed blocks use different colours (`DiffViewConnectorAdd`, `…Delete`, `…Change`).
- Each document keeps its natural shape and real line numbers: no filler lines are inserted. A deletion is a thin band from the deleted lines to the point where they were removed on the other side (and the reverse for additions).
- Line backgrounds and word highlights as in the single view, on both sides.
- Panes use `nowrap`, except files whose filetype is in `wrap_filetypes` (default `markdown`): both panes soft-wrap (`wrap`, `linebreak`, `breakindent`, `nolist`, as vim-pencil's soft mode), set before the first draw and given back when the view closes.

## Editing
- The right pane is your real file buffer when the new side is the working tree, so you can edit it with LSP; the diff and connectors update after edits (debounced 120 ms).
- Otherwise both panes are read-only scratch buffers.

## Synced scrolling
- Scrolling either pane scrolls the other so corresponding lines stay level at the middle of the window: in unchanged regions the offset between sides is constant; inside a changed block the other side moves proportionally across the block.
- The mapping is a sorted array of block boundaries; each scroll does one binary search (O(log blocks)).
- Soft-wrapped panes count screen rows: the middle is the line at the middle row of the scrolled pane, and the other pane's topline is the one that puts the mapped line at its middle row (nearest whole line); its cursor is kept 'scrolloff' screen rows inside. Each scroll measures at most a window height of lines (`nvim_win_text_height`, one line per call).
- Horizontal scrolling is mirrored between the panes (nothing to mirror when they wrap).
- The cursor line is mirrored as a highlighted line on the other side.

## Connector drawing
Two renderers; option `connector_renderer` (`"auto"`) picks one (see [highlights-options.md](highlights-options.md)).

### Image connectors (Kitty graphics)
- Like IntelliJ's diff divider: each band's top and bottom edges are cubic Béziers from the left rows to the right rows, control points at 30% / 70% of the gutter width, drawn as one anti-aliased image per gutter (`ribbon.lua`).
- Fill = the panes' line colours, so a band continues the highlighted lines on both sides: deleted blocks `DiffViewDelete`, added `DiffViewAdd`, changed blocks a left → right gradient from one to the other. A 1 px edge line in the stronger tint (`DiffViewConnectorDelete` / `…Add`) outlines each band. A side with no lines tapers to a thin line on the boundary.
- The image is drawn at the terminal's real cell size in pixels (read from the terminal, option `kitty_cell_px` when it reports none), transmitted with a virtual placement and shown through Unicode placeholders (`U+10EEEE` + row/column diacritics, image id in the foreground colour) in the gutter buffer, so Neovim moves and clips it like text (the shared transport `pack_local.kitty`, [core/specs/kitty.md](../../core/specs/kitty.md); `diff_view.kitty` binds it to the options below).
- Redrawn on scroll, resize, colour scheme change and focus gain; an unchanged view is not re-sent. Two image ids alternate so the old image stays on screen until the new one has arrived (no flicker).
- One image per scroll step: on `WinScrolled` the gutter first lets scroll sync move the other pane, then draws the final layout once. (Before, it drew a half-synced band, then the synced one a moment later: two images per step.)
- Font size changes: the cell size is re-read on `VimResized` and focus gain, and, while a connector shows images and Neovim has focus, once a second (one `ioctl`, a redraw only when it changed), so a font change that keeps the rows and columns is picked up too. Neovim's server runs detached from the terminal and never receives `SIGWINCH`, so there is no signal to wait for.
- Transfer: a temp file the terminal reads and deletes (`t=t`), in Neovim's own temp dir with `tty-graphics-protocol` in the name; files the terminal did not read are removed after 3 s and when Neovim exits. Inline base64 chunks when the terminal refuses temp files.
- Detection (`"auto"`): needs a terminal UI (not Neovide), `termguicolors` and LuaJIT. Outside tmux, a graphics query (inline and temp file) followed by DA1 is sent once per Neovim; an `OK` before the DA1 reply means supported. This covers Kitty, Ghostty and herdr running in them (herdr decodes the images from its panes and redraws them). Inside tmux (it answers DA1 itself and swallows replies), `tmux` is asked for `allow-passthrough` and the client terminal (kitty or ghostty) and commands are wrapped for DCS passthrough. Re-checked when a UI attaches or `termguicolors` changes.
- Until detection answers, and whenever it fails, block characters are drawn. An error reply for one of our images drops temp files, then images.
- `:DiffViewInfo` shows the renderer in use and why.

### Block characters
- Each band's top and bottom edge follow an S-curve (`3t² − 2t³`) from the left rows to the right rows across the gutter width.
- Drawn with cell characters: full blocks for the band body, upper/lower half blocks for half-row precision at the edges.

### Both
- Only blocks visible in either pane are drawn; work per redraw is O(gutter width × visible rows) (image: about 3 ms for a full-height gutter).
- Blocks partly scrolled out are clipped at the window edge.
- A soft-wrapped pane's band ends sit at its lines' screen rows, measured for the lines in view (and two rows past it); lines above the view and further below count one row each, which keeps the ends in order.

## Navigation
- `<leader>j` / `<leader>k` in either pane: next / previous changed block, both panes follow; "No more changes" at the ends.
- Panels: `<leader>2` old, `<leader>3` new.

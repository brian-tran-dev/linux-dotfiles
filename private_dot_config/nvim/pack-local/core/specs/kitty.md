# Kitty graphics

## Behavior
- `require("pack_local.kitty")`: images in the terminal through the Kitty graphics protocol, shared by diff-view's image connectors and the scrollbar. Moved here from diff-view (its `diff_view.kitty` is now a thin binding to its own options).
- Images are RGBA, transmitted with a virtual placement (`U=1`) and shown through Unicode placeholders (`U+10EEEE` + row/column diacritics, the image id in the foreground colour), so Neovim moves, clips and redraws them like text. `placeholder_lines(cols, rows)`, `id_color(id)`, `alloc_id()`, `transmit(id, rgba, w, h, cols, rows)`, `delete(ids)`.
- Ids: a random 24-bit base per Neovim (other programs in the same terminal are unlikely to collide), sequential after that.
- Transfer: a temp file the terminal reads and deletes (`t=t`), in Neovim's own temp dir with `tty-graphics-protocol-packlocal-` in the name; files the terminal did not read are removed after 3 s, past 16 pending, and when Neovim exits. Inline base64 chunks when the terminal refuses temp files.
- Commands go only to the attached terminal (`nvim_ui_send`), wrapped for tmux passthrough inside tmux. Nothing leaves the machine.

## Detection
- `resolve(mode)` with the caller's option: `"cells"` answers `"cells"` and leaves the shared state alone (diff-view forcing block characters does not turn the scrollbar's images off); `"kitty"` skips the probe; `"auto"` detects once per Neovim.
- Needs a terminal UI (not Neovide), `termguicolors` and LuaJIT. Outside tmux, a graphics query (inline and temp file) followed by DA1; an `OK` before the DA1 reply means supported (Kitty, Ghostty, herdr in them). Inside tmux, `tmux` is asked for `allow-passthrough` and the client terminal.
- Re-checked when a UI attaches or `termguicolors` changes. An error reply for one of our images drops temp files, then images. `on_change(key, fn)` tells callers when the answer flips.
- `status()` (status, reason, medium) and `describe(label)` for info views.

## Cell size
- `cell_size(px)`: a caller's `{ w, h }` option when given, else the terminal's (`TIOCGWINSZ` on Neovim's terminal fds), else an estimate.
- While something listens and Neovim has focus, the size is re-read once a second (one `ioctl`; listeners are told only when it changed), since Neovim's server gets no `SIGWINCH` and a font change may keep the rows and columns. `remeasure()` re-reads it now.

## Tests
- `tests/test_kitty.lua`: placeholders, id colour, inline and temp-file commands (file name, removal), a caller forcing cells leaving the shared state, headless detection and `describe`, cell size option vs measured, deleting only our own images. Detection replies, pruning and polling are covered through diff-view's `tests/test_kitty.lua`.

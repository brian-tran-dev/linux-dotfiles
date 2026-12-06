# Rendering

## Drawn rows only
- Uses a decoration provider (`nvim_set_decoration_provider`) with `on_win` and `on_range`.
- `on_win` does no line work: it only says whether the buffer is attached and enabled (`:ColorHlToggle`, `skip_lsp_color_buffers`).
- Ephemeral extmarks are set in `on_range`, which Neovim calls only for rows it actually draws, normally one whole row at a time.
- Rows hidden in closed folds (`zc`, `zM`, diff-mode folds of unchanged text) are never read; a cursor move that redraws no rows costs only the `on_win` call.
- When a range covers part of a row (horizontal scroll with `nowrap`, a long wrapped line), only colors inside it are marked.
- Marks are set again on every redraw, so edits show immediately (no debounce) and marks are never stale.
- Lines longer than `max_line_len` (4000 bytes) are skipped (minified files).

## Caching
- Parse results are cached by line text in one cache shared by all buffers (results do not depend on the buffer), so a line is parsed once even if several buffers contain it.
- Two generations of at most 2048 lines / 1 MB of line text each; when the newer one is full it becomes the older one and the previous older one is dropped, so lines still in use survive.
- Lines without colors share one empty result table.
- `setup()` clears the cache (results depend on the options); nothing is persisted.

## Highlight groups
- One group per color, `ColorHl_<rrggbb>`, at most 2048 (Neovim never frees group names and fails with E849 at about 20000 groups).
- When the pool is full, the least-recently-used group is recolored and reused for the new color, so its name may no longer match its color.
- Safe because marks are ephemeral and set again on every redraw: colors on screen stay correct while fewer than 2048 distinct colors are visible at once.
- `:colorscheme` (which runs `:hi clear`) marks every group for redefinition; each is redefined the next time it is drawn, no new groups are created.

## Buffers
- Attaches on every `FileType` event (colorizer's `filetypes = { "*" }`), and to already-loaded buffers with a filetype at setup.
- Never attaches to `terminal` or `prompt` buffers.
- Per-buffer state is only "attached" and the LSP-color flag; it is dropped on `BufWipeout`/`BufDelete`.

## Privacy
- No files written, no network, nothing persisted.

# Rendering

## Viewport only
- Uses a decoration provider (`nvim_set_decoration_provider` `on_win`).
- On every redraw only the window's visible rows (`toprow`..`botrow`) are read and highlighted with ephemeral extmarks.
- Scrolling therefore only processes newly drawn rows; edits are reflected on the next redraw with no debounce delay and no stale marks.

## Caching
- Parse results are cached per buffer, keyed by line text, so unchanged lines are never re-parsed.
- The cache is capped at 2000 distinct lines per buffer, then reset; it lives in memory only.
- Lines longer than 4000 bytes are skipped (minified files).

## Buffers
- Attaches on every `FileType` event (colorizer's `filetypes = { "*" }`), and to already-loaded buffers with a filetype at setup.
- Never attaches to `terminal` or `prompt` buffers.
- State is dropped on `BufWipeout`/`BufDelete`.

## Privacy
- No files written, no network, nothing persisted.

# Single view (VSCode style)

## What you see
- One pane with the new version of the file.
- Added lines: green line background (`DiffViewAdd`).
- Deleted lines: shown as virtual lines in place, red background (`DiffViewDelete`), with syntax highlighting of the old text and their old line number in the number column.
- Changed lines: the old line(s) as deleted virtual lines directly above the new line(s); the words that differ are highlighted more strongly on both sides (`DiffViewDeleteText`, `DiffViewAddText`).
- Line pairing and word highlights come from the diff engine ([diff-engine.md](diff-engine.md)).

## Editing
- When the new side is your working tree (default comparison, untracked and added files), the pane shows your real file buffer: edit, save, undo, LSP diagnostics, completion, formatting and go-to-definition all work as usual.
- After an edit the diff is recomputed (debounced 120 ms, `edit_debounce_ms`) from the buffer contents, not the file on disk.
- Deleted lines are drawn over your file (virtual lines), never inserted into it. `j`/`k` at a deleted block moves the cursor into a read-only overlay of those lines (floating window anchored to the block, same wrap, old line numbers), where you can move, search, select and yank; moving past either end, `q` or `<Esc>` return to the file.
- Entering and leaving the overlay scrolls as little as moving onto real lines would: a block already in view does not scroll; entering downwards at the bottom of the window scrolls just enough for the block's last row to reach the bottom; entering upwards at the top reveals the block at the top; leaving moves one more row. (A block at the end of the file, below the last line, is shown with that line at the top.)
- Historical sides (`:dnow`, `:dcmp`, `:diffLog`, deleted files) use one read-only scratch buffer holding old and new lines in unified order: deleted lines are real lines (red, with their old line numbers in the number column), so the cursor, search and yank work across them; both sides keep syntax highlighting; no LSP attaches.

## Navigation
- `<leader>j` / `<leader>k` jump to the next / previous change (start of an added/changed block, or the line where lines were deleted); at either end the cursor stays and "No more changes" is shown.
- Long deleted lines: with `wrap` on, a long deleted line is split over several virtual rows (at the window width, not at word boundaries; the overlay wraps the same way); with `wrap` off, deleted lines follow horizontal scrolling with the text.
- Files whose filetype is in `wrap_filetypes` (default `markdown`; read-only views use the sides' filetype) soft-wrap the pane while shown (`wrap`, `linebreak`, `breakindent`, `nolist`), set before the first draw and given back when the view closes. Other files keep the window's own `wrap`.

## Rendering
- Extmarks are placed only for the visible lines plus one screen above and below, and updated on `WinScrolled`; a 10,000-line file with thousands of changes costs the same per scroll as a small one.
- Old-side syntax highlighting is computed once per old file version (treesitter string parser on the old text) and kept with the cached diff; only the visible deleted lines are converted into virtual-line chunks.
- One extmark namespace per pane; only the affected range is cleared on update.
- Window-scoped namespaces (read-only syntax and diff colours) also cover the pane's sticky-scroll floats (`diffctl.scope`); the floats draw the diff colours plain (layout.md, `w:sticky_scroll_plain`).

## Edge cases
- Deletion at the top of the file: virtual lines above line 1. At the end: below the last line.
- Whole-file added: all lines green, no virtual lines. Whole-file deleted: read-only scratch buffer with the old content, all lines red.
- git-lens is paused for a buffer while it is shown in a session, so its blame lines do not mix with deleted lines; it resumes when the session hides or ends.

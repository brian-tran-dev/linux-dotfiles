# Performance

## Rendering
- Diff extmarks (line backgrounds, word highlights, deleted virtual lines) exist only for the visible lines plus one screen above and below; newly exposed lines are rendered on `WinScrolled`.
- Tree highlights (status colours, marks) are placed for visible rows only.
- Connector gutters redraw only the blocks visible in either pane.
- Cursor and scroll handlers are O(1) or O(visible rows); scroll sync is one binary search (soft-wrapped panes add one `nvim_win_text_height` per line in view, for the middle line and the new topline).

## Debouncing
- Tree preview while moving: 60 ms (`preview_debounce_ms`).
- Re-diff after edits: 120 ms (`edit_debounce_ms`).
- Refresh on focus / file writes: 200 ms.
- A newer request cancels the pending older one; results that arrive for a file no longer shown are dropped.

## Caches (memory only)
- Recently viewed files keep their documents, results and old-side highlight captures in an LRU cache capped at 32 MB (`cache_mb`).
- The next and previous files in the tree are prefetched in the background after the current one is shown.
- Keys are content based (blob ids, buffer `changedtick`), so cached entries are never stale.
- `:diffToggle` hide and `:dend` drop the whole cache; only the small session state (and marks) stay.

## Processes
- One long-running `git cat-file --batch -Z` serves all file contents instead of one process per file.
- Listing commands for a refresh run in parallel.
- Branch index: one streaming `rev-list`, stopped as soon as every history commit has been seen.

## Rust
- The diff engine and the branch index run in Rust when the library is built ([diff-engine.md](diff-engine.md), [branch-index.md](branch-index.md)); everything else is Lua because it is either O(visible rows) or done by git itself.

## Targets (measured by the tests on this machine)
- Re-diff of a 10,000-line file after a one-line edit: under 2 ms with Rust.
- Opening a session with 1,000 changed files: tree shown in under 150 ms.
- Scrolling a diff with thousands of changes: under 1 ms of plugin work per scroll.

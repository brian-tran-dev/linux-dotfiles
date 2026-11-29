# Current-line blame

## Behavior
- A virtual line above the cursor line shows who last changed that line, when, and the commit summary.
- Updates on every `CursorMoved` using an O(1) lookup in the cached blame (no git call).
- Lines with unsaved or uncommitted changes show `You • Uncommitted changes`.
- The text above the cursor moves down by one line while the cursor is on a line (accepted trade-off).

## Deduplication with block headers
- When the cursor is on a block's first line and both point to the same commit, only the current-line blame is shown.
- When they point to different commits, both lines are shown in one mark: block header first, then the current-line blame closest to the code.
- When the cursor leaves the line, the block header is restored.

## Top of window
- Virtual lines above the window's top line are normally hidden.
- When the cursor is on the top line, the view's `topfill` is raised so the blame line stays visible.

## Edge cases
- No blame yet (still running, untracked file, outside a repo): nothing is shown.
- Line numbers shift while typing; the blame is refreshed after the debounce (see [async-blame.md](async-blame.md)).

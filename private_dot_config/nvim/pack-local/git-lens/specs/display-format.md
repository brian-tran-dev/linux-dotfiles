# Display format

## Text
- Format: `<author>, <relative time> • <commit summary>`, e.g. `Brian Tran, 3 days ago • fix hover parsing`.
- Only the commit summary (first line of the message) is shown; no commit hash.
- Uncommitted or unsaved lines: `You • Uncommitted changes`.

## Relative time
- `just now` (< 45 s), `N minutes ago`, `N hours ago`, `yesterday`, `N days ago`, `N weeks ago`, `N months ago`, `N years ago`.
- Computed from the author time at render time, so it stays current.

## Placement
- Virtual lines are placed above the line (`virt_lines_above`).
- They start at the first code column, after the sign and number columns (not `virt_lines_leftcol`).
- `virt_lines_overflow = "trunc"`: they do not scroll horizontally with `nowrap`, and long text is cut at the window edge.

## Safety
- Author names and commit summaries come from git and are sanitized: terminal escape sequences and control characters are removed.

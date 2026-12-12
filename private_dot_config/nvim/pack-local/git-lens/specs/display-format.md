# Display format

## Text
- Format: `<author>, <relative time> • <commit summary>`, e.g. `Brian Tran, 3 days ago • fix hover parsing`.
- Only the commit summary (first line of the message) is shown; no commit hash.
- Uncommitted or unsaved lines: `You • Uncommitted changes`.

## Relative time
- `just now` (< 45 s), `N minutes ago`, `N hours ago`, `yesterday`, `N days ago`, `N weeks ago`, `N months ago`, `N years ago`.
- Computed from the author time at render time, so it stays current.

## Placement
- Virtual lines are placed above the line (`virt_lines_above`), after the sign and number columns (not `virt_lines_leftcol`).
- The text starts at the indentation of the line below it (the cursor line, or the first line of the block), so a method's header sits over the method. A blank line counts as deep as the indent guides drawn on it.
- The cells before the text carry the indent guides indent-blankline draws on that line (copied from its marks, highlights included: the scope's colour too), so the guides run on through the blame line. Without indent-blankline they are blank.
- indent-blankline redraws its guides after a delay (scope changes on cursor moves): it tells git-lens through its `VIRTUAL_TEXT` hook which rows it drew, and the blame lines on those rows are placed again once it is done.
- `virt_lines_overflow = "trunc"`: virtual lines do not scroll sideways with `nowrap`; long text is cut at the window edge.
- Scrolled sideways, the cells before the text shrink by the scrolled amount, so the text stays over the code until the indentation has scrolled past; then it is pinned at the left edge. Marks are placed again when a window's sideways scroll changes (the buffer's marks follow the window with the cursor).
- At least 20 cells of the text stay in view: in a narrow window the indentation is shortened.

## Safety
- Author names and commit summaries come from git and are sanitized: terminal escape sequences and control characters are removed.

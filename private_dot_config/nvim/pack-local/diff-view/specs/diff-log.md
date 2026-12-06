# File history (`:diffLog`)

## History list (side menu)
- Every commit that changed the current buffer's file, newest first, following renames (`git log --follow`).
- Each commit is a block:
  ```
  a1b2c3d
    Author: Jane Doe
    Date: 2 hours ago (2026-12-06 09:14)
    feature/login
    main
    origin/main
  ```
- First line: abbreviated commit hash (git's default length).
- `Author:` the author name.
- `Date:` relative time, then the exact local date and time in brackets.
- Relative time: "just now" (< 1 minute), then "N minutes ago", "N hours ago", "N days ago", "N months ago", "N years ago" (singular for 1, e.g. "1 day ago").
- Branch lines: every local and remote branch that contains the commit. The first is the branch whose last update is the oldest; the rest follow newest-updated first. "Last updated" is the committer date of the branch tip.
- A commit on no branch (only reachable from tags or a detached HEAD) shows `(no branch)`.
- Branch lines appear when the branch index is ready ([branch-index.md](branch-index.md)); until then "loading branches…" is shown under each commit.
- Read-only like the file tree; the same no-op edit keys.

## Keys
- `j` / `k`: move line by line; the diff pane follows the commit block under the cursor (debounced 60 ms).
- `<leader>j` / `<leader>k`: jump to the next (older) / previous (newer) commit.
- `<CR>` / `l` / `<Right>`: focus the diff pane.

## Diff pane
- Shows the file at that commit against the commit's first parent, using the file's path at that commit (renames followed).
- The commit that created the file: everything added. Merge commits: against the first parent.
- Read-only in both view modes; `<leader>j` / `<leader>k` in the diff pane jump between changes, not commits.

## Loading
- The history is read with one streaming `git log --follow -z` process (hash, author name, author time, parents); the list renders as commits arrive.
- Author names are cleaned of control characters before display.

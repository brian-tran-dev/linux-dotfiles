# Asynchronous blame

## Running git
- `git -C <dir> rev-parse --show-toplevel HEAD` finds the repo root and HEAD commit.
- `git -C <root> blame --porcelain --contents - -- <path>` runs with the buffer's current contents on stdin, so unsaved edits are blamed correctly.
- Both run through `vim.system` with argument lists (no shell) and never block the UI.
- Results from an older run are discarded if a newer run started meanwhile.

## When blame runs
- When a buffer is first entered (`BufEnter`/`BufWinEnter`).
- After edits (`TextChanged`, `TextChangedI`) and saves (`BufWritePost`), debounced by 150 ms.
- Cursor movement and scrolling never run git.

## Skipped buffers
- Non-file buffers (`buftype` set), unnamed buffers, URLs (`scheme://`), files that don't exist on disk.
- Buffers with more than 20 000 lines.
- Files outside a git repository, untracked files, repositories without commits.

## Disk cache
- Only used when a blame took longer than 50 ms.
- Key: SHA-256 of HEAD commit + repo-relative path + SHA-256 of the buffer contents, so entries never go stale.
- Stored via `pack_local.cache` in `~/.cache/nvim/pack-local/git-lens/` (files `0600`, 20 MB cap, LRU eviction).
- Stored compactly: list of commit hashes, run-length encoded line map, and author/time/summary per commit.
- `:PackLocalCacheClear git-lens` clears it.

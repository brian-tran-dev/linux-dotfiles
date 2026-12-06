# Asynchronous blame

## Running git
- `git rev-parse --show-toplevel HEAD` (in the file's directory) finds the repo root and HEAD commit; once a directory's root is known, `git -C <root> rev-parse HEAD` is enough.
- When HEAD or the file's repo path changed, two processes run in parallel: `git blame --incremental --no-textconv <head> -- <path>` (blame of the committed file) and `git cat-file blob <head>:<path>` (its text at HEAD).
- Every call is `vim.system` with an argument list (no shell), never blocks the UI, and is hardened: `-c protocol.allow=never` (no transport, no partial-clone lazy fetch), `GIT_TERMINAL_PROMPT=0`, `GIT_OPTIONAL_LOCKS=0`. `--no-textconv` keeps a repo's textconv command from running and keeps line numbers equal to the blob's.
- A newer load kills the processes of the one it supersedes (also on detach); the load sequence is checked before any output is parsed, so superseded output is never parsed.
- Several buffers asking about one repo at once share one `rev-parse`.

## Edits (no git)
- Edits never start a process: the HEAD blame is mapped onto the buffer with `vim.text.diff(head_text, buffer_text, { result_type = "indices", indent_heuristic = true })`, debounced by 150 ms after `TextChanged`/`TextChangedI`.
- Unchanged lines keep their commit at their new row; lines inside changed hunks are uncommitted (`You • Uncommitted changes`). This covers unsaved, saved-but-uncommitted and staged changes, like `git blame --contents` did.
- The diff uses git's default alignment (indent heuristic), so the same lines show as uncommitted as with `git blame --contents`.
- The HEAD text is compared the way Neovim read the buffer: CRLF dropped for `fileformat=dos`, BOM dropped when `bomb` is set, and the buffer ends with a newline only when `eol` is set (an untouched file without a final newline shows no uncommitted line).
- A write bumps `changedtick`, so `BufWritePost` remaps right away instead of waiting for the debounce.
- About 4 ms (diff) / 6 ms (whole step incl. re-render) on a 20 000-line file.

## When git runs
- When a buffer is first attached (`BufEnter`/`BufWinEnter` of a buffer shown in a window).
- HEAD check (one `rev-parse`, debounced 150 ms): on `BufEnter`, `FocusGained` (buffers shown in the current tab; hidden ones check on their next `BufEnter`) and `BufWritePost`/`BufFilePost`. Blame runs again only if HEAD or the path changed.
- Cursor movement, scrolling and edits never run git.

## Skipped buffers
- Non-file buffers (`buftype` set), unnamed buffers, URLs (`scheme://`), files that don't exist on disk (a new file attaches once written).
- Buffers with more than 20 000 lines. A buffer that grows past the limit drops its marks (instead of leaving them misplaced) until it shrinks again.
- Files outside a git repository, repositories without commits, untracked files / files not in HEAD: nothing is shown. This is remembered per buffer (and "not a repo" per directory), so edits and `BufEnter` start no process; it is retried on `BufWritePost` and `FocusGained`.

## Disk cache
- Only used when the blame took longer than 50 ms.
- Key: SHA-256 of HEAD commit + repo-relative path (the blame of a commit never changes), so entries never go stale and are hit on every reopen; a hit runs only `cat-file`.
- Entries are checked against the HEAD text's line count; a damaged entry is ignored and replaced.
- Stored via `pack_local.cache` in `~/.cache/nvim/pack-local/git-lens/` (files `0600`, 20 MB cap, LRU eviction).
- Stored compactly (format `v = 2`): list of commit hashes, run-length encoded line map, and author/time/summary per commit.
- `:PackLocalCacheClear git-lens` clears it.

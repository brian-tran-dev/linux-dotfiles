# Git access

## How git is started
- Always `vim.system({ "git", ... })` with an argument list; never a shell string.
- Every call starts with `git --no-pager -C <repo root> -c protocol.allow=never -c core.fsmonitor=false -c log.showSignature=false -c color.ui=never`.
- Environment: `GIT_TERMINAL_PROMPT=0` (never ask for credentials), `GIT_OPTIONAL_LOCKS=0` (status/diff do not write the index or take `index.lock` while you use git yourself), `GIT_LITERAL_PATHSPECS=1` (paths with `*` or `:(` are taken literally), `GIT_NO_LAZY_FETCH=1` (honoured by git ≥ 2.44).
- Diff commands add `--no-ext-diff --no-textconv`, so no external diff or text-conversion programs from any git config run.
- Paths are passed after `--`, or on stdin NUL-separated (`--pathspec-from-file=- --pathspec-file-nul`), so names starting with `-` or containing newlines are safe.
- All calls are asynchronous; the UI never waits on git.

## No network
- `protocol.allow=never` makes git refuse every transport. Verified on git 2.43 with a local partial clone: a plain `git show` of a missing file fetched it from the remote, while with this setting git failed with "transport 'file' not allowed" and fetched nothing.
- No `fetch`, `pull`, `push`, `ls-remote` or submodule updates are ever run. Remote branches come from your local `refs/remotes` only.
- `core.fsmonitor=false` and `log.showSignature=false` stop git from starting fsmonitor hooks or gpg.

## Read-only towards the repository
- Commands used: `rev-parse`, `diff`, `ls-files`, `status --porcelain=v2`, `cat-file --batch`, `log`, `rev-list`, `for-each-ref`, `show --stat` (the `:dsingle` picker preview), and `add -N` on the temporary index only.
- Revisions typed by you (`:dcmp`, `:dsingle`) that start with `-` are refused before any git call; resolved revisions are passed after `--end-of-options` where git takes options.
- Never: `add` on the real index, `commit`, `checkout`, `switch`, `reset`, `restore`, `stash`, `merge`, `rebase`, `rm`, `mv`.
- The only writes the plugin makes are to buffers you are editing (normal `:w` saves them), conflict accepts into the file buffer, and the temporary index below.

## Temporary index (unstaged moves and untracked files)
- The real index (`git rev-parse --git-path index`) is copied to a file from `vim.fn.tempname()` (Neovim's private temp directory, mode 0600).
- Untracked files (`git ls-files -o --exclude-standard -z`) are marked intent-to-add in the copy with `GIT_INDEX_FILE` set, then the unstaged and `--numstat` listings run against it.
- The copy is deleted as soon as those commands finish, also on error. Your real index is never touched.
- If this step fails (unusual index setups), untracked files are still listed as `??`, and an unstaged move shows as ` D` plus `??`.

## File contents
- One long-running `git cat-file --batch -Z` process per shown session (NUL-separated requests and replies, so any path works); requests like `HEAD:path` or `:path` are queued and answered in order.
- Working-tree contents are read from disk with `vim.uv`, or from the loaded buffer if it has unsaved changes.
- The process is stopped on `:diffToggle` hide and `:dend`.

## Untrusted text
- Paths, author names, branch names and commit data are data: control characters and escape sequences are stripped before they are put in buffers, virtual text, floats or notifications.
- The raw values are used only as git arguments and for copying; nothing from git output is ever passed to `vim.cmd`, `load` or a shell.

## Nothing stored
- No cache files and no log files; all state is in memory (see [sessions.md](sessions.md)). The only file created is the temporary index, deleted immediately.

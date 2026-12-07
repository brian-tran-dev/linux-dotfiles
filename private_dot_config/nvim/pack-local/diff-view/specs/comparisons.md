# Comparisons

## Default: working changes (`:diffCommit`, `:dwork`)
- Shows everything not committed yet: staged, unstaged and untracked files, each compared `HEAD` → working tree (the file as it is on disk, or the loaded buffer if it has unsaved edits).
- Files ignored by `.gitignore` are never listed.
- The right side is your working tree, so it is editable in both view modes.

## `:dnow`
- `HEAD` against its first parent; for the first commit of a repository, against an empty tree.
- Both sides are read-only.

## `:dsingle [commit|branch]`
- One commit against its first parent, like `:dnow` for any commit; for the first commit of a repository, against an empty tree.
- The argument is anything git resolves to a commit (hash or short hash, branch, tag, `HEAD~3`); a branch means its tip commit, resolved once (the comparison stays on that commit if the branch moves later). The title and `:dinfo` name it by its short hash: `abc1234~1 → abc1234`.
- Not a commit (or starting with `-`): "Not a commit: …" and the current comparison stays.
- Without an argument: a picker of the commits reachable from `HEAD`, newest first, at most `commit_list_max` (default 5000; the title says so when the list was cut). Rows show short hash, date, branches and tags, subject and author; fuzzy matching covers all of them.
  - Opened again while `:dsingle` shows a commit, the list starts on that commit's row (centred), not on the first one.
  - snacks.nvim picker when installed: the preview shows the commit's header, full message and changed files (`git show --stat`), read when the row is first previewed and kept while the picker is open. The start row is found by hash when the picker shows; if the rows are not matched yet (long lists), it is set as the target of the next render.
  - Otherwise `vim.ui.select`, which cannot start on a row: the shown commit is marked `← shown`.
- Completion offers the same revisions as `:dcmp`. Both sides are read-only.

## `:dcmp <a> <b>`
- Direct comparison `<a>` (left / old) → `<b>` (right / new), like `git diff <a> <b>`.
- `<a>` and `<b>` accept anything git resolves to a commit: branches, remote branches, tags, hashes, `HEAD~3`.
- Completion offers local branches, remote branches, tags and the 50 most recent commits (short hash).
- Exactly two arguments; otherwise the usage line is shown.
- Both sides are read-only.

## Status letters — working changes (two columns, like lazygit)
- First column = staged (`HEAD` → index), second column = unstaged (index → working tree); a space means no change in that column.
- `M` modified, `A` added, `D` deleted, `R` renamed or moved, `T` type changed (e.g. file ↔ symlink).
- `??` untracked (new file never added).
- Examples: `M ` staged, ` M` unstaged, `MM` both, `A ` new staged file, `RM` staged rename then edited, ` R` moved but not staged yet.
- Colours: first column green (staged), second column red (unstaged), `??` red.

## Status letters — commit comparisons (one column)
- `:dnow`, `:dcmp` and `:diffLog` have no staging, so one letter: `M`, `A`, `D`, `R`, `T`.

## Renames and moves
- One letter `R` for both a new name and a new folder, like lazygit.
- The row shows the new path with `← old/path` after it (dimmed); the diff compares the old file to the new one, so edits made together with the move are shown.
- Detection uses git's default similarity (50%).
- Unstaged moves (file moved on disk, not added yet) are also shown as ` R`: listing uses a temporary copy of the index in which untracked files are marked intent-to-add (see [git-access.md](git-access.md)). Your real index is never modified.

## How the lists are built
- Staged column: `git diff --cached -M --name-status -z` on the real index.
- Unstaged column: `git diff -M --name-status -z` on the temporary index (untracked files from `git ls-files -o --exclude-standard -z` marked intent-to-add).
- Line counts (`+N −M`): `git diff HEAD -M --numstat -z` on the temporary index.
- Commit comparisons: `git diff -M --name-status -z <a> <b>` and `--numstat -z`.
- All commands run asynchronously; the tree appears when the name list is ready and counts fill in after.

## Special files
- Binary files: no text diff; the main pane shows "Binary file" with old and new sizes.
- Submodules: the main pane shows the old and new submodule commit.
- Symlinks: the link target is diffed as a one-line text.
- Very large files (default > 10 MB on either side): "File too large to diff" with sizes; above 1,000 changed lines in one block, word-level highlights are skipped for that block (line highlights stay).
- Deleted files: the old content is shown read-only, all lines marked deleted.
- Added and untracked files: the whole file is marked added; editable when it is in the working tree.

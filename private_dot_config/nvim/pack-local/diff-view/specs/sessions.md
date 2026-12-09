# Sessions

## Kinds of session
- `:diffCommit` — review changes: by default everything not committed yet (staged, unstaged and untracked) against `HEAD`; see [comparisons.md](comparisons.md). `:diffCommit work` is the same as no argument; `:diffCommit now` starts on `HEAD` against its parent instead (the shell alias `rv` runs `nvim -c 'DiffCommit now'`).
- `:diffConflict` — resolve merge/rebase/cherry-pick conflicts; see [conflicts.md](conflicts.md).
- `:diffLog` — history of the current buffer's file; see [diff-log.md](diff-log.md).
- Each session opens in its own new tab page; the tab you came from is remembered.

## One session at a time
- Only one session exists. Starting another kind (or the same kind again) replaces the current one: its tab closes and the new one opens.
- Replacing keeps read marks (see [marks.md](marks.md)); everything else of the old session is dropped.

## `:diffToggle` — hide / restore
- With a session shown: hides it. The session tab closes, you return to the tab you came from, and every session command and key is removed (including those attached to real file buffers).
  - Hidden from inside the session (any of its windows) while a file's diff is shown: you land on that file at the diff's cursor line and column, at the same screen row as far as the window allows. The file is opened as `:edit` would (jump list, so `CTRL-O` goes back; alternate file), in a window of that tab already showing it, else the window you are in, else the first plain file window; never a float or a `'winfixbuf'` window.
  - The file as it is in the working tree: in `:diffLog` the log's file, and when the diff showed a commit's version (`:dnow`, `:dcmp`, `:dsingle`, a history commit) the line is followed into the file's current text ([diff-engine.md](diff-engine.md) "Following a line"). Without a working-tree file (deleted), a folder summary shown, or hidden from another tab: nothing is opened.
- With a session hidden: restores it exactly as left, in a new tab, then refreshes the file list (files may have changed meanwhile).
  - The diff comes back on the same file and line, at the same screen row, with focus where it was (the diff pane you were in, or the side menu). In `:diffLog` that is the same commit and line.
  - The file changed meanwhile (edited and saved in another tab, conflicts resolved, `:dnow` after a new commit): the line is followed through the changes, diffing the file as it was at hide against it now (the same engine as the diff, [diff-engine.md](diff-engine.md) "Following a line"). Lines added or removed above it shift it; when the line itself was edited, the cursor goes to its new version; when it was deleted, to the line after it.
  - The file is no longer in the list: its nearest neighbour opens as usual, at its first change.
  - The side menu comes back open or closed as it was. Hiding deletes the tree buffer, which closes its window: that close is not taken as you closing the menu.
  - With the side menu closed, the item restored is the one the main area showed (there is no tree cursor to read then).
- With no session in memory (fresh start or after `:dend`): shows the notification "No diff session".
- Kept while hidden (in memory): session kind, comparison (working changes / `:dnow` / `:dcmp a b` / log file), view mode, side menu open or closed, expanded folders, current file or commit, cursor and scroll positions, the diff's cursor line, screen row and focused pane, marks. Also the shown file's text (new side, one file, not in `:diffLog` whose commits never change), only to follow the cursor line on restore; dropped once restored.
- Dropped while hidden to free memory: every other file content, computed diffs, highlight caches, the `git cat-file` process. They are recomputed on restore.
- Closing the session tab yourself (`:tabclose`, `:q` on its last window) counts as `:diffToggle` (hide), not `:dend`. The diff's position is read when you leave the tab, since a closed tab's windows can't be read.

## `:dend` — end
- Closes the session tab and forgets everything, including marks.
- Removes every session command, key and abbreviation; afterwards only the global entry commands exist.
- Real file buffers that were edited in the session stay loaded with their changes (normal Vim rules apply: unsaved changes are kept and `:q` warns about them).

## Starting a session
- Repository root: from the current buffer's file directory, else the current working directory (`git rev-parse --show-toplevel`).
- Outside a git repository: notification "Not a git repository"; nothing opens.
- `:diffCommit` with no changes: the session opens with an empty tree and "No changes" in the main pane.
- `:diffConflict` with no conflicted files: notification "No conflicts"; nothing opens.
- `:diffLog` on a buffer with no file or a file with no git history: notification "No history for this file"; nothing opens.

## Automatic refresh
- On `FocusGained`, on `BufWritePost` of any file inside the repository, and on restore: re-list files and re-diff the current file (debounced 200 ms).
- The tree keeps folder expansion, cursor file and marks across refreshes; a file that disappeared moves the cursor to its nearest remaining neighbour.

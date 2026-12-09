# Search the changed files (`<leader>fg`)

`:diffCommit` sessions only (every comparison: working changes, `:dnow`, `:dsingle`, `:dcmp`). In conflict and history sessions, and outside session windows, `<leader>fg` stays your normal grep.

## What is searched
- The text of every file listed in the tree, both sides of its diff: each line of the new side (added or unchanged) and each deleted line of the old side. A match can therefore be an added, a deleted or an unchanged line. Unchanged lines are searched once (they are on both sides).
- Lines are lined up with the plugin's own diff engine, so "added / deleted / unchanged" is exactly what the main area shows.
- Working-tree files are read from their buffer when one is loaded (unsaved edits included), otherwise from disk. Other sides come from git (`git cat-file`, the session's blob cache when it already holds them).
- Skipped: binary files, submodules, files over `max_file_mb`, and every file after `search_max_mb` of text in all. The picker title says how many files are searched and how many were skipped: `Grep 12 changed files (1 skipped)`.
- Everything is read once when `<leader>fg` is pressed and kept in memory only while the picker is open. Nothing is written to disk; no process runs per keystroke. "Reading N files to search…" appears when reading takes longer than 400 ms.

## Matching
- Live: results follow the query as you type, like your global `<leader>fg` (snacks grep).
- Regex by default, in ripgrep's syntax (`|`, `( )`, `(?: )`, `+ ? * {n,m}`, lazy `*? +? ??`, `\b`, `\w \d \s`, classes `[…]`); `= @ % < > & ~` are plain characters. It is run as a Vim very-magic pattern (`matchstrlist()`), translated from that syntax. An invalid pattern (while typing `foo(`) shows no results.
- `<a-r>` (snacks' regex toggle) switches to plain text: the query is matched literally.
- Smart case: case is ignored unless the query has an uppercase letter (escapes such as `\S` do not count).
- One result per matching line, every match in it highlighted; at most `search_max_results` lines.

## The picker (snacks.nvim)
- Rows: `−` (deleted, red) / `+` (added, green) / blank (unchanged), file icon and path, `:line:col`, then the line with the matches highlighted. The line number is the old file's for a deleted line (its old path after a rename), the new file's otherwise.
- Order: the tree's order (folders first), then the order of the lines in the single view.
- Preview: the file as the single view shows it, deleted and added lines in place with their background colours and `−`/`+` signs (no row numbers, they would not be line numbers), the cursor on the match. Title: `path  ·  deleted, old line N` / `added, line N` / `line N`.
- Pick: shows that file's diff, moves the tree cursor onto it and focuses the main area, the cursor on the match (line and column):
  - single view, read-only: on the row, deleted or not;
  - single view, your editable working-tree file: added and unchanged lines in the buffer; a deleted line opens the deleted-lines overlay with the cursor on that line (see [single-view.md](single-view.md));
  - multiple view: a deleted line focuses the old (left) pane, others the new (right) pane.
- Without snacks.nvim: `vim.ui.input` for the query (regex), then `vim.ui.select` with the matches.

# Git

## gitsigns (`lua/plugins/gitsigns.lua`)
- Default gitsigns setup: change signs in the sign column, hunk actions via `:Gitsigns`.

## git-lens (pack-local)
- Blame as virtual lines, IDE code-lens style: `author, relative time • commit summary` (no hash).
- One line above each function/class/method with its most recent change (treesitter; no headers without a parser).
- One line above the cursor line with that line's blame; hidden duplicate when the block header is the same commit.
- Lines start at the indentation of the code below them, with the indent guides running through them (copied from indent-blankline, scope colour included). Scrolled sideways they stay over the code until the indentation scrolls past, then stay pinned at the left edge.
- Unsaved edits show `You • Uncommitted changes`.
- Blames the committed file once per HEAD commit (local git only: no prompts, no network, no locks); edits are mapped onto that blame inside Neovim, so typing never runs git.
- HEAD is re-checked on `BufEnter`, `FocusGained` and save; files outside a repo or untracked run no git on edits.
- `<leader>tb` / `:GitLensToggle` toggles it.
- Details: [../pack-local/git-lens/specs/index.md](../pack-local/git-lens/specs/index.md).

## diff-view (pack-local, replaces codediff.nvim)
- Git diffs, conflicts and file history in their own tab: side menu on the left, diff on the right.
- Two view modes: `single` (VSCode style, one pane, deleted lines shown in place) and `multiple` (JetBrains style, old | new side by side with connector bands and synced scrolling). Default `single`; switch with `:dview single|multiple`. Markdown files soft-wrap in both views (option `wrap_filetypes`); in `multiple` the synced scrolling and connector bands follow the wrapped rows; other files are `nowrap` there.
- Connector bands are smooth anti-aliased curves (IntelliJ style) in terminals with Kitty graphics: Kitty, Ghostty, herdr inside them, tmux with `allow-passthrough on`. Elsewhere (Neovide, other terminals) they are drawn with block characters. `:DiffViewInfo` shows which one is used and why; option `connector_renderer = "auto" | "kitty" | "cells"`.
- Global commands (type them in lowercase, they expand):
  - `:diffCommit [work|now]` — `work` (the default): review everything not committed yet (staged, unstaged, untracked) against `HEAD`; `now`: the last commit (HEAD vs its parent). From the shell: `rv` (fish alias for `nvim -c 'DiffCommit now'`).
  - `:diffConflict` — resolve merge/rebase/cherry-pick conflicts.
  - `:diffLog` — history of the current file (follows renames), with the branches containing each commit.
  - `:diffToggle` (`<leader>rv`, global) — hide / restore the session (keeps state and read marks); "No diff session" when there is none. Hiding it from inside the diff leaves you on the file it showed, at the diff's line (`CTRL-O` goes back); for a commit's version the line is followed into the file as it is now. Restoring comes back on the same file and line, with focus where it was; if you edited the file meanwhile, the line is followed through your changes (lines added above shift it, an edited line keeps the cursor on its new version, a deleted one moves it to the next line).
  - `:DiffViewBuild` builds the Rust core; `:DiffViewInfo` shows the backend (Rust or Lua fallback) and the session.
- Session-only commands (removed when the session is hidden or ended):
  - `:dend` end the session and forget everything; `:dview single|multiple`; `:dinfo` branch/commit info float.
  - In `:diffCommit`: `:dnow` (HEAD vs its parent), `:dsingle <commit|branch>` (that commit vs its parent; with no argument, a picker of the commits newest first with a message and changed-files preview, opening on the commit shown now), `:dcmp <a> <b>` (two revisions, Tab completes), `:dwork` (back to working changes).
- Keys in every session panel: `<C-s>` toggles the side menu (outside a session it stays the file explorer; reopened, its cursor is on the file shown), `<leader>1`–`<leader>9` focus panel N (numbers in each panel title). A title too long for its panel wraps onto up to 3 rows in a strip above the main area (the middle of a longer one is cut), and goes back to one row when it fits. In `:diffCommit`, `<leader>ff` finds among the changed files only (snacks picker) and opens the pick's diff; `<leader>fg` searches the text of those files, old and new side, so a match can be an added, a deleted or an unchanged line (live, regex like your global grep, `<a-r>` plain text; picking puts the cursor on the match, a deleted line in the overlay or the old pane). `<leader>/` opens a help modal: the keys that work in this panel first, then every command available, with hints.
- File tree: its title counts the files listed (`[1] Files (12)`, `[1] Conflicts (3)`). `j`/`k` preview, `<CR>`/`l`/`o` expand/collapse or focus the diff, right-click (from any panel) expands/collapses a folder without moving the cursor or opens a file, `h` parent folder, `<leader>j`/`<leader>k` next/previous sibling folder, `ca` collapse others, `sa` expand all, `y` copy-path menu (2×2: Relative, Absolute, Name with / without .ext; hjkl + `<CR>`/`o`), `mv`/`md`/`mc`/`ma` mark read / unmark / clear / mark all. Status columns like lazygit (`M `, ` M`, `MM`, `R`, `??`). Sticky header: always shows every folder of the cursor row over the top of the tree as one path (`src/page/app/`, bold coloured slashes; blank on top-level rows), as tall as the path needs, sitting above the first row at the top of the list; when the cursor ends up under it (`k`, or the header growing) the list scrolls just enough to bring the cursor out below it.
- History list (`:diffLog`): `<leader>j`/`<leader>k` next (older) / previous (newer) commit.
- Diff panes: `<leader>j`/`<leader>k` next/previous change ("No more changes" at the ends). Your working-tree file is the real buffer: edit, save and use LSP in place.
- Single view, deleted lines: in read-only diffs they are real lines you can move through, search and copy; on your editable file they are drawn over it, and `j`/`k` at a deleted block moves the cursor into a read-only overlay of those lines (copy works there; moving past either end returns to the file).
- Conflicts: `<leader>ao` / `<leader>at` / `<leader>ab` accept ours / theirs / both (one undo step each). Single view edits the file in place; multiple view is ours | result | theirs, accept only. Nothing is ever staged for you.
- `:dinfo`: focused float with soft wrap, read-only (select/copy/search work), `q`/`<Esc>` close, `<leader>j`/`<leader>k` move between sections (header, the current commit's message, the other commit's message; `:dcmp` adds the commits only on each side).
- No network (git runs with `protocol.allow=never`), never writes your repository or index, nothing stored on disk.
- Details: [../pack-local/diff-view/specs/index.md](../pack-local/diff-view/specs/index.md).

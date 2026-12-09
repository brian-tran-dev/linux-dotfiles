# Commands & keymaps

## Lowercase command names
- Neovim only allows user commands that start with a capital letter, so each command is a real capitalized command plus a command-line abbreviation with the name you type.
- The abbreviation expands only when it is the whole command typed at the start of a `:` command line (`<expr>` check on `getcmdtype()` and `getcmdline()`), so `:diffthis`, `:diffupdate`, search, and text containing the same words are never touched.
- Tab completion works after the expansion (e.g. `:dcmp <Tab>`, `:dview <Tab>`).

## Global commands (always available)
- `:diffCommit [work|now]` → `:DiffCommit` — start a commit/changes session on the given comparison: `work` (the default, also with no argument) = the uncommitted changes, `now` = `HEAD` against its parent (what `:dnow` shows), loaded directly without the working changes first. Useful from the shell: `nvim -c 'DiffCommit now'` (`:dnow` itself cannot be passed with `-c`: it only exists once the session is up, which happens asynchronously). Completes `work` and `now`; any other argument shows the usage line.
- `:diffConflict` → `:DiffConflict` — start a conflict session.
- `:diffLog` → `:DiffLog` — start a history session for the current file.
- `:diffToggle` → `:DiffToggle` — hide / restore the session, or "No diff session". The config maps `<leader>rv` to it globally (`lua/plugins/diff-view.lua`).
- `:DiffViewBuild` — build the Rust core (see [build.md](build.md)).
- `:DiffViewInfo` — show which backend (Rust or Lua) is active and the session state.

## Session-local commands
- Exist only while a session is shown; removed by `:diffToggle` (hide) and `:dend`.
- `:dend` → `:DEnd` — end the session and forget everything (all session kinds).
- `:dview single|multiple` → `:DView` — switch the view mode (all session kinds); completes `single`, `multiple`.
- `:dinfo` → `:DInfo` — branch/commit info float (all session kinds); see [info.md](info.md).
- `:dnow` → `:DNow` — `HEAD` against its first parent (`:diffCommit` only).
- `:dsingle [commit|branch]` → `:DSingle` — one commit against its first parent; without an argument, a picker of `HEAD`'s commits, newest first (`:diffCommit` only, see [comparisons.md](comparisons.md)). Completes like `:dcmp`.
- `:dcmp <a> <b>` → `:DCmp` — compare two revisions; both arguments complete local branches, remote branches, tags and the 50 most recent commits (`:diffCommit` only). An argument starting with `-` is refused ("Not a revision"), so it can never reach git as an option.
- `:dwork` → `:DWork` — back to the default working-changes comparison (`:diffCommit` only).

## Keys in every session panel
- `<C-s>` (normal, visual, insert) — toggle the side menu (open and focus / close). Outside a session `<C-s>` stays your file explorer.
- `<leader>1`–`<leader>9` — focus panel N (numbers shown in each panel's winbar, see [layout.md](layout.md)); `<leader>1` also opens the side menu when it is hidden. No bare digit is mapped, so counts keep working everywhere.
- `<leader>/` — help modal: the keys that work here (this panel's first), then the available commands with hints; see [help.md](help.md).
- `<leader>ff` (`:diffCommit` only) — fuzzy-find among the files listed in the tree, nothing else. Picking one shows its diff, moves the tree cursor onto it (opening its folders) and focuses the diff pane; works with the side menu hidden too. Uses the snacks.nvim picker when installed (status letters, file icon, a preview of the working-tree file; other comparisons preview a short summary), otherwise `vim.ui.select`. In conflict and history sessions, and outside session windows, `<leader>ff` stays your normal file finder.
- `<leader>fg` (`:diffCommit` only) — live search through the text of the files listed in the tree, old and new side, so matches come from added, deleted and unchanged lines; regex by default, `<a-r>` for plain text, smart case. Picking a match shows it with the cursor on it (a deleted line of your editable file opens the deleted-lines overlay; in the multiple view the old pane). See [search.md](search.md). Elsewhere `<leader>fg` stays your normal grep.

## Side menu — file tree (`:diffCommit`, `:diffConflict`)
- `j` / `k`, `<Down>` / `<Up>` — move; the main area previews the file, or shows a folder summary on a folder.
- `<CR>`, `l`, `o`, `<Right>` — on a folder: expand / collapse. On a file: focus the diff pane.
- Right-click — on a folder: expand / collapse it, leaving the cursor and the main area as they are; on a file: open it and focus its diff. Works from any session panel (see [file-tree.md](file-tree.md)).
- `h`, `<Left>` — jump to the parent folder (from any row).
- `<leader>j` / `<leader>k` — on a folder: next / previous sibling. On a file: next / previous sibling of its parent folder.
- `ca` — collapse every other folder, keeping this folder and its children as they are (on a file: acts on its parent folder).
- `sa` — expand every folder.
- `y` — copy-path modal (see [copy-path.md](copy-path.md)).
- `mv` / `md` — mark / unmark the file, or every file in the folder, as read.
- `mc` — clear all marks. `ma` — mark every file.
- Insert and edit keys (`i a I A O c C s S x X d D p P r R J u <C-r>`) are no-ops: the side menu cannot be edited at all. (`o` expands / collapses in the file tree; in the history list it stays a no-op.)

## Side menu — history list (`:diffLog`)
- `j` / `k`, `<Down>` / `<Up>` — move line by line; the diff follows the commit under the cursor.
- `<leader>j` / `<leader>k` — next (older) / previous (newer) commit.
- `<CR>`, `l`, `<Right>` — focus the diff pane.
- Same no-op edit keys as the file tree.

## Diff and conflict panes
- `<leader>j` / `<leader>k` — next / previous change (diff) or conflict block (conflict) in this file; at either end it stays and shows "No more changes" / "No more conflicts".
- `<leader>ao` / `<leader>at` / `<leader>ab` — accept ours / theirs / both for the conflict block under the cursor (conflict sessions only).

## Deleted lines (single view)
- Read-only diffs: deleted lines are real lines of the pane, so `j`/`k`, search, visual selection and yank work across them.
- Your editable file: `j`/`<Down>` on the line just before a deleted block, or `k`/`<Up>` on the line just after it, moves the cursor into a read-only overlay of the deleted lines (without a count). Inside it `j`/`k` move, `v`/`y`/search work, edit keys do nothing; moving past either end, `q` or `<Esc>` return to the file.

## `:dinfo` window
- `<leader>j` / `<leader>k` — next / previous section; `q` / `<Esc>` — close. See [info.md](info.md).

## Keys on real file buffers
- In editable panes the pane shows your real file buffer, which could also be open in another tab. Session keys and commands attached to it check the window they run in; outside a session window they fall through to the key's normal behaviour or your own mapping.
- Any buffer-local mapping of yours that a session key shadows is saved and restored when the session is hidden or ended.

## which-key
- Every session key has a `desc`, so which-key shows labels; `<leader>a` is registered buffer-locally as the group "accept" (conflict panes only).

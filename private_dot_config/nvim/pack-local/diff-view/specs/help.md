# Help modal (`<leader>/`)

## Opening
- `<leader>/` in any session panel (side menu, diff, conflict and summary panes, all session kinds) opens a modal; `<leader>/` again, `q` or `<Esc>` close it, and so does moving to another window. Focus returns to the panel it was opened from.
- Outside session windows `<leader>/` is not touched (real file buffers fall through like every session key).
- Hidden or ended sessions close it.

## Window
- A centred floating window over the editor (rounded border, at most 100 columns, fits the editor height and scrolls when longer), titled with the comparison and view mode, e.g. `diff-view · HEAD → working tree · single view`; the footer shows its keys.
- Read-only: `j`/`k` move by screen line, edit keys do nothing, `<leader>j` / `<leader>k` jump to the next / previous group (like `:dinfo`'s sections).
- Long lines wrap with their continuation under the description column.

## Content
- **Keybinds** first, in groups. The group of the panel the cursor is in comes first, marked "(this panel)" (from a diff pane in the single view, its deleted-lines keys come right after it), then "Every panel", then the other groups of this session:
  - Every panel: `<C-s>`, `<leader>1 … <leader>9` (hint: this session's panel numbers and names, e.g. `1 Files · 2 old · 3 new`), `<leader>ff` and `<leader>fg` (`:diffCommit` only), `<leader>/`.
  - File tree (`:diffCommit`, `:diffConflict`), History list (`:diffLog`), Diff panes (`:diffCommit`, `:diffLog`), Conflict panes (`:diffConflict`).
  - Deleted lines: only in the single view when the pane holds your real file (`:diffCommit` working changes).
- **Commands** below: "This session" (`:dview` with the current mode, `:dinfo`, `:dnow` / `:dsingle` / `:dcmp` / `:dwork` in `:diffCommit`, `:dend`), then "Any time" (`:diffToggle`, `:diffCommit`, `:diffConflict`, `:diffLog`, `:DiffViewInfo`, `:DiffViewBuild`).
- Every row: the key or command, what it does, and a dimmed hint after ` — ` where one helps (arguments, what Tab completes, edge behaviour).
- The rows are data in `help.lua`; each key row names the session mappings behind it and each command row its command, and tests check that they exist in every session kind, so the modal cannot list a key that does nothing.

## Highlights
- `DiffViewHelpTitle` (Keybinds / Commands), `DiffViewHelpGroup` (group rules), `DiffViewHelpHere` ("this panel"), `DiffViewHelpKey` (keys and commands), `DiffViewHelpHint` (hints).

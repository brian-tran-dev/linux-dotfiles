# Testing

## How to run
- `nvim --clean --headless -l pack-local/diff-view/tests/run_all.lua` runs every Lua test.
- Rust unit tests: `CARGO_TARGET_DIR=$(mktemp -d) cargo test --offline` in `rust/`, then delete that directory.
- Each test builds its own temporary git repositories; nothing outside the temp directory is touched.

## Lua tests
- Sessions: start, replace, `:diffToggle` hide/restore (state and marks kept), "No diff session", `:dend` (everything gone, commands and keys removed from every buffer, including real file buffers and shadowed mappings restored).
- Commands: abbreviations expand only as the whole command; `:dcmp` completion; local commands missing outside a session.
- Comparisons: two-column status for `M `, ` M`, `MM`, `A `, `RM`, ` R` (unstaged move), `??`, ignored files hidden, real index unchanged, temporary index deleted.
- Tree: sorting, flattening, `j`/`k` preview, `<leader>j`/`<leader>k`, `h`, `<CR>`/`l`, `ca`, `sa`, no-op edit keys, sticky header rows and height, sticky header closed with the side menu, mouse wheel reaching the end of the list with a four-row header (no scrolling past the last row), `k` under the header scrolling back.
- Side menu: reopened (after `<C-s>` or `:close`, with the tree redrawn while hidden) on the shown file without opening it again; history list reopened on the shown commit. `<leader>ff`: mapped only in commit sessions, lists only the tree's files, opens and focuses the pick, with the snacks picker (stubbed) and `vim.ui.select`, also with the side menu hidden.
- Copy modal: grid movement with hjkl and arrows, `<CR>`/`o`, both registers set.
- Marks: `mv`/`md`/`mc`/`ma` on files and folders, folder full/partial state, auto-clear when the diff changes, kept on touch without change.
- Help modal (`test_help.lua`): groups per session kind, panel and view (this panel first, deleted-lines keys only for an editable single view, `<leader>ff` and `:dnow`/`:dcmp`/`:dwork` only in commit sessions), layout (headings, full-width group rules, aligned descriptions, hint highlights), window keys (`<leader>j`/`<leader>k` groups, `q`/`<Esc>`/`<leader>/` close and return focus, leaving closes, edit keys inert). In commit, conflict and history sessions every key the modal lists is mapped on the right buffers and every listed command exists; hiding the session closes it.
- Single view: virtual deleted lines, word ranges, edit → debounced re-diff, change navigation ends, overlay scrolling (block at the bottom: scrolls by its rows only; at the top: revealed in place; leaving: one row; in view: none).
- Multi view: scroll sync mapping, connector rows, read-only vs editable right pane.
- Image connectors (`test_kitty.lua`, capture sink instead of a terminal): placeholder text and diacritics, temp-file / inline / tmux-wrapped commands, temp files removed, reply parsing, probe outcomes (OK before DA1, temp file refused, DA1 only), Bézier curve shape, raster fill / gradient / anti-aliasing / thin sides, connector image mode (re-send only on change, alternating ids, survives `:colorscheme`, falls back to cells, deletes images on close), at most one image per synced scroll step, cell size re-read while focused (redraw only on change, no checks unfocused, with block characters or without connectors).
- Child Neovim (`H.child()` in `tests/lib/helpers.lua`): an embedded headless Neovim driven over RPC, for behaviour that needs the real main loop — `WinScrolled` / `CursorMoved` firing by themselves and mouse wheel input. After each key it wakes the child's loop once more, as a terminal does.
- Conflicts: marker parsing (with and without base sections, broken markers), accept ours/theirs/both as one undo step, switching views keeps resolutions, `:w` from the three-pane view.
- History: `--follow` across a rename, relative date wording, branch ordering, `(no branch)`, commit navigation.
- Git hardening: every spawned argv contains `protocol.allow=never` and the other flags; nothing written outside the temp index.

## Equality tests (Rust == Lua)
- Line diff, pairing and word ranges on real files from this config and 3,000 random edit rounds: both backends must produce valid diffs (applying them turns old into new), and the Rust diff's changed-line count must stay within 5% of `vim.diff` (histogram) on the same input.
- Hand-written cases (moved blocks, blank-line boundaries, renamed identifiers, one-character edits, UTF-8 text) have expected outputs that the Rust engine must match exactly; the Lua fallback may group lines differently.
- Branch index: Rust bitset results equal `git for-each-ref --contains` for every commit in generated histories with merges.

## Rust tests
- Fuzzing for panics: 200,000 random inputs in debug mode with overflow checks.
- Incremental splices equal a full reload after random edits.
- Performance targets from [performance.md](performance.md), reported (not failed) when the machine is busy.

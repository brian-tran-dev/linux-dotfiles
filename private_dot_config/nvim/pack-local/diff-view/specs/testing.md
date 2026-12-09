# Testing

## How to run
- `nvim --clean --headless -l pack-local/diff-view/tests/run_all.lua` runs every Lua test.
- Rust unit tests: `CARGO_TARGET_DIR=$(mktemp -d) cargo test --offline` in `rust/`, then delete that directory.
- Each test builds its own temporary git repositories; nothing outside the temp directory is touched.

## Lua tests
- Sessions: start, replace, `:diffToggle` hide/restore (state and marks kept), "No diff session", `:dend` (everything gone, commands and keys removed from every buffer, including real file buffers and shadowed mappings restored).
- Commands: abbreviations expand only as the whole command; `:dcmp` completion; local commands missing outside a session; a revision starting with `-` refused.
- Async replies: a file list answered after its session ended is not applied to the next session.
- `:diffCommit now|work`: `now` starts on `HEAD` against its parent (HEAD's files, title), `work` on the working changes; both complete; another argument shows the usage line.
- `:dsingle`: short hash, branch, relative revision and first commit (empty tree) resolved; unknown revisions keep the comparison; the commit's own files, its title and `:dinfo` heading; the picker newest first with `vim.ui.select` (shown commit marked) and the snacks picker (stubbed): opening on the shown commit's row (also before the rows are matched, and again after a pick), row format, preview with message and changed files, confirm. `commit_list` order, fields, refs and cap.
- Comparisons: two-column status for `M `, ` M`, `MM`, `A `, `RM`, ` R` (unstaged move), `??`, ignored files hidden, real index unchanged, temporary index deleted.
- Tree: sorting, flattening, `j`/`k` preview, `<leader>j`/`<leader>k`, `h`, `<CR>`/`l`, `ca`, `sa`, right-click (folder toggles with the cursor kept, collapsing the cursor's folder moves it there, a file opens or is focused when shown, sticky-header rows map to their folder, clicks off the rows do nothing), no-op edit keys, sticky header rows and height, sticky header closed with the side menu, mouse wheel reaching the end of the list with a four-row header (no scrolling past the last row), `k` under the header scrolling back.
- Side menu: reopened (after `<C-s>` or `:close`, with the tree redrawn while hidden) on the shown file without opening it again; history list reopened on the shown commit. `<leader>ff`: mapped only in commit sessions, lists only the tree's files, opens and focuses the pick, with the snacks picker (stubbed) and `vim.ui.select`, also with the side menu hidden.
- Copy modal: grid movement with hjkl and arrows, `<CR>`/`o`, both registers set.
- Marks: `mv`/`md`/`mc`/`ma` on files and folders, folder full/partial state, auto-clear when the diff changes, kept on touch without change.
- Help modal (`test_help.lua`): groups per session kind, panel and view (this panel first, deleted-lines keys only for an editable single view, `<leader>ff` and `:dnow`/`:dcmp`/`:dwork` only in commit sessions), layout (headings, full-width group rules, aligned descriptions, hint highlights), window keys (`<leader>j`/`<leader>k` groups, `q`/`<Esc>`/`<leader>/` close and return focus, leaving closes, edit keys inert). In commit, conflict and history sessions every key the modal lists is mapped on the right buffers and every listed command exists; hiding the session closes it.
- Single view: virtual deleted lines, word ranges, edit → debounced re-diff, change navigation ends, overlay scrolling (block at the bottom: scrolls by its rows only; at the top: revealed in place; leaving: one row; in view: none).
- Multi view: scroll sync mapping, connector rows, read-only vs editable right pane.
- Image connectors (`test_kitty.lua`, capture sink instead of a terminal): placeholder text and diacritics, temp-file / inline / tmux-wrapped commands, temp files removed, reply parsing, probe outcomes (OK before DA1, temp file refused, DA1 only), Bézier curve shape, raster fill / gradient / anti-aliasing / thin sides, connector image mode (re-send only on change, alternating ids, survives `:colorscheme`, falls back to cells, deletes images on close), at most one image per synced scroll step, cell size re-read while focused (redraw only on change, no checks unfocused, with block characters or without connectors).
- Child Neovim (`H.child()` in `tests/lib/helpers.lua`): an embedded headless Neovim driven over RPC, for behaviour that needs the real main loop — `WinScrolled` / `WinResized` / `CursorMoved` firing by themselves, mouse wheel and click input (`c.click(button, row, col)`). After each key it wakes the child's loop once more, as a terminal does. Poll it with pauses, not with RPC calls inside `vim.wait`'s condition.
- Right-click in a session (child): from the tree and from a diff pane (focus stays), a quick second click on the same row (`<2-RightMouse>`), a file opened and focused, and a click in a pane keeping its normal behaviour.
- Search (`test_search.lua`): patterns (smart case, literal and regex, ripgrep literals `= < > & ~ @ %` kept literal, `(?:`, lazy quantifiers, `\b`, classes), rows (each line once, composite order, old / new line numbers), matches (positions, cap, invalid pattern). In a session with the snacks picker stubbed: mapped on the tree and the diff pane, title with the skipped binary file, added / deleted / unchanged lines, deleted and new files, tree order, regex and `<a-r>` literal, smart case, row format, the preview (rows in place, colours, signs, cursor, title); picks in the editable single view (added line; deleted line → overlay on that line; deleted file), unsaved edits found, the multiple view (old pane focused for a deleted line, new pane otherwise), a `:dnow` comparison (read-only rows); the `vim.ui.input` + `vim.ui.select` fallback.
- Panel titles (`test_header.lua`): wrapping (break points, separators at the start of rows, long pieces, multibyte widths), the row cap with the middle cut, strip text (columns, separators, highlights); in a session: the strip for a long title (pane winbars cleared, side menu keeps its winbar and full height, rows add up), multiple view (each title over its panel, separators), back to winbars for short titles (`%<`, gutter rows level, flat layout), side menu toggles, focus bouncing off, buffers wiped by `:dend`; in a child, re-flow when the editor gets narrower and wider.
- Headless test scripts must not mix `print()` and `:redraw`: Neovim 0.12.6 then crashes in its screen update with no UI attached (seen without diff-view involved); tests write to stderr instead.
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

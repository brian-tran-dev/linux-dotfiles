# diff-view — feature specs

Git diff, conflict and file-history views with a VSCode-like single view and a JetBrains-like multi-panel view. Replaces codediff.nvim; design inspired by diffbandit.nvim (Apache 2.0), written from scratch. Loaded by `lua/plugins/diff-view.lua`.

Status: implemented (Lua UI, Rust diff engine and branch index with a Lua fallback).

- [sessions.md](sessions.md) — `:diffCommit` / `:diffConflict` / `:diffLog`, one session at a time, `:diffToggle` hide/restore, `:dend`, what stays in memory.
- [commands-keymaps.md](commands-keymaps.md) — every command and key, which are global and which are session-local, how lowercase commands work.
- [layout.md](layout.md) — the session tab, numbered panels, `<leader>1`–`9`, Ctrl+s side menu, `:dview single|multiple`.
- [comparisons.md](comparisons.md) — what is compared (working changes, `:dnow`, `:dcmp`, `:dwork`), status letters, renames, untracked files.
- [file-tree.md](file-tree.md) — the side-menu file tree: rows, keys, sticky folder-path header, folder summary, preview.
- [copy-path.md](copy-path.md) — `y`: the 2×2 copy-path modal.
- [search.md](search.md) — `<leader>fg`: live search through both sides of the changed files (added, deleted and unchanged lines).
- [marks.md](marks.md) — read marks (`mv` `md` `mc` `ma`), highlight, lifetime, auto-clear.
- [single-view.md](single-view.md) — VSCode-style inline diff in one pane, editable with LSP when it is the working tree.
- [multi-view.md](multi-view.md) — JetBrains-style side-by-side panes with a connector gutter and synced scrolling.
- [conflicts.md](conflicts.md) — `:diffConflict`: single view (edit in place + accept) and three-pane view (accept only).
- [diff-log.md](diff-log.md) — `:diffLog`: file history list with author, dates and containing branches.
- [help.md](help.md) — `<leader>/`: modal with the keys that work here, then the available commands, with hints.
- [info.md](info.md) — `:dinfo`: branch/commit info float with sections, soft wrap and markdown-highlighted bodies.
- [diff-engine.md](diff-engine.md) — the Rust diff engine: algorithms, incremental updates, FFI protocol, Lua fallback.
- [branch-index.md](branch-index.md) — which branches contain each commit, in one pass, ordered by branch recency.
- [git-access.md](git-access.md) — how git is run: no network, no helper programs, read-only, temporary index.
- [performance.md](performance.md) — viewport rendering, caches, debouncing, memory release, targets.
- [build.md](build.md) — `:DiffViewBuild`: offline Rust build, temporary target dir, what ends up on disk.
- [highlights-options.md](highlights-options.md) — highlight groups and setup options.
- [testing.md](testing.md) — headless tests and Rust/Lua equality tests.

# sticky-scroll — feature specs

VS Code's sticky scroll: the first lines of the scopes the view is inside (functions, classes, headings, blocks) stay at the top of each file window while you scroll through them, up to 5 lines and a quarter of the window. Clicking one goes there (VS Code's mouse rules); a key jumps to one, or asks which.

- [scopes.md](scopes.md) — where scopes come from: aerial's outline, treesitter folds, indentation (VS Code's three models, in its order), and their kinds.
- [behavior.md](behavior.md) — which lines stick and when, the cursor never under them, which windows (diff-view panes included), `<leader>gh` and its picker, the mouse, `:StickyScrollToggle`, `<leader>th`, options, what differs from VS Code.
- [rendering.md](rendering.md) — one-row floats showing the buffer itself, the gutter and line numbers (a window's own `statuscolumn` too), the kind icons on their background, the hover colour, what each event costs, the API for other plugins.

Files:
- `lua/sticky_scroll/init.lua` — windows, floats, events, the cursor rule, the jump key and the mouse, commands' functions.
- `lua/sticky_scroll/model.lua` — the scope trees (outline, folds, indentation).
- `lua/sticky_scroll/state.lua` — pure: candidate scopes for a view and which of them stick.
- `plugin/sticky_scroll.lua` — `:StickyScrollToggle`, `:StickyScrollInfo`.
- `tests/test_sticky.lua` — behaviour; `tests/test_perf.lua` — time budgets; `tests/lib/screen.lua` — UI client for screen checks (copy of scrollbar's).

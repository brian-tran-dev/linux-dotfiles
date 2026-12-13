# sticky-scroll — feature specs

VS Code's sticky scroll: the first lines of the scopes the view is inside (functions, classes, headings, blocks) stay at the top of each file window while you scroll through them, up to 5 lines and a quarter of the window. Visual, plus a key to jump to one of them; no mouse.

- [scopes.md](scopes.md) — where scopes come from: aerial's outline, treesitter folds, indentation (VS Code's three models, in its order).
- [behavior.md](behavior.md) — which lines stick and when, the cursor never under them, which windows, `:StickyScrollToggle`, `<leader>th`, `<leader>gs`, options, what differs from VS Code.
- [rendering.md](rendering.md) — one-row floats showing the buffer itself, the gutter and line numbers, colours and the shadow line, what each event costs.

Files:
- `lua/sticky_scroll/init.lua` — windows, floats, events, the cursor rule, focus, commands' functions.
- `lua/sticky_scroll/model.lua` — the scope trees (outline, folds, indentation).
- `lua/sticky_scroll/state.lua` — pure: candidate scopes for a view and which of them stick.
- `plugin/sticky_scroll.lua` — `:StickyScrollToggle`, `:StickyScrollInfo`.
- `tests/test_sticky.lua` — behaviour; `tests/test_perf.lua` — time budgets; `tests/lib/screen.lua` — UI client for screen checks (copy of scrollbar's).

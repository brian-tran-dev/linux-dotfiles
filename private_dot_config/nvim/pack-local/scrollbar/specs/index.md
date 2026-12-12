# scrollbar — feature specs

VS Code's vertical scrollbar for each file window and diff-view diff pane: its overview ruler (where diagnostics, git changes, search matches and the cursor are) with the slider on top (where the view is). Visual only: no clicks or drags.

- [behavior.md](behavior.md) — which windows get a bar, where it sits, when it shows, `:ScrollbarToggle`, `<leader>ts`, options.
- [geometry.md](geometry.md) — screen-row measuring (folds, wraps, virtual lines), VS Code's scroll height and slider maths, checkpoints, what each event costs.
- [marks.md](marks.md) — diagnostics, gitsigns hunks, search matches while highlighted, the cursor.
- [rendering.md](rendering.md) — the look (VS Code's overview ruler and slider), Kitty image renderer, block-character fallback, colours, frame cap.

# scrollbar — feature specs

A visual scrollbar for each file window and diff-view diff pane: where the view is, and where diagnostics, git changes, search matches and the cursor are. Visual only: no clicks or drags.

- [behavior.md](behavior.md) — which windows get a bar, where it sits, when it shows, `:ScrollbarToggle`, `<leader>ts`, options.
- [geometry.md](geometry.md) — screen-row measuring (folds, wraps, virtual lines), checkpoints, what each event costs.
- [marks.md](marks.md) — diagnostics, gitsigns hunks, search matches while highlighted, the cursor.
- [rendering.md](rendering.md) — the look (track, thumb, edge ticks), Kitty image renderer, block-character fallback, colours, frame cap.

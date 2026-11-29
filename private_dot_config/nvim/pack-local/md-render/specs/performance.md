# Performance

## Architecture
- No treesitter queries in the renderer: a line scanner classifies every line (heading, fence, list, task, quote, callout, rule, table, front matter).
- Whole-buffer scan on attach and `debounce_ms` (120 ms) after the last `TextChanged`/`TextChangedI`; ~1 ms for 3,300 lines.
- Only rows in the visible range ± `margin` (20) are rendered; `WinScrolled` renders rows that just became visible.
- Table layouts are computed once per scan per table and cached by content (up to 64 per buffer).
- `CursorMoved` does no layout work: it re-renders only the previous and the new cursor line (anti-conceal swap).
- The cursor line is shown raw only when Neovim itself un-conceals it: the current mode's letter is not in `'concealcursor'` (vim-pencil sets it to `c`, so normal/insert/visual are raw). `ModeChanged` and `OptionSet concealcursor` re-check it.
- While a re-scan is pending (buffer changed since the last scan), cursor and scroll handlers do nothing, so stale line numbers are never rendered.
- One extmark namespace (`md_render`); clears only what it re-renders.

## Measured (headless, Neovim 0.12.6, treesitter warmed up, renderer time only)
- 3,300-line file with 150 tables / code blocks / callouts:
  - attach 1–2 ms (Rust), 2–5 ms (Lua); full re-scan + re-render ~1 ms (Rust), ~2 ms (Lua);
  - cursor move ~0.22 ms; page-down ~0.2–0.3 ms.
- 2,579-line prose file (novel.md): attach < 1 ms, cursor move ~0.05 ms, page-down ~0.06 ms.
- For comparison, render-markdown.nvim added ~2.5–6 ms per cursor move on the same files.
- Most remaining cost when scrolling is Neovim's own treesitter highlighting / `conceal_lines`, which md-render does not add to.

## Benchmark
- `nvim --clean --headless -l tests/bench.lua <file.md>`

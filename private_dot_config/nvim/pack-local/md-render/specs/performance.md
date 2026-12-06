# Performance

## Architecture
- No treesitter queries in the renderer: a line scanner classifies every line (heading, fence, list, task, quote, callout, rule, table, front matter).
- Whole-buffer scan on attach (~1 ms for 3,300 lines, ~4 ms for 20,000).
- Only rows in the visible range ± `margin` (20) are rendered; `WinScrolled` renders rows that just became visible.
- Table rows are found lazily (walking the scan from a visible table row), layouts are computed once per scan per table and cached by content (up to 64 per buffer).
- `CursorMoved` does no layout work: it re-renders only the previous and the new cursor line (anti-conceal swap).
- The cursor line is shown raw only when Neovim itself un-conceals it: the current mode's letter is not in `'concealcursor'` (vim-pencil sets it to `c`, so normal/insert/visual are raw). `ModeChanged` and `OptionSet concealcursor` re-check it.
- One extmark namespace (`md_render`); clears only what it re-renders.

## Buffer tracking
- Changes arrive through `nvim_buf_attach` `on_lines` (no `TextChanged` autocmds): insert mode, popup-menu completion, undo, `:s`, formatters and external tools all count, and writing the file (`:w`, which bumps `changedtick` without changing text) never makes the scan look stale.
- `on_lines` records one dirty row range (current coordinates) plus the total line delta and arms the debounced update (`debounce_ms`, 120 ms).
- While an update is pending, cursor and scroll handlers do nothing, so stale line numbers are never rendered.
- `on_reload` (buffer replaced in place, e.g. `:checktime` with `autoread`) asks for a full re-scan.
- `on_detach` (buffer unloaded: `:bunload`, `:e!`, wipe) detaches md-render, so the `FileType` that follows a reload attaches again from scratch.
- The callbacks hold only the buffer number and a token, never the state; after a detach they return `true` on the next change, and the debounce timer is closed, so closed buffers (LSP hover floats included) free everything.

## Incremental re-scan (`lua/md_render/incremental.lua`)
- Scanner state carried between rows: front matter (decided at row 0 by a whole-document search), an open fence, table and callout continuation, and one row of look-ahead (a pipe line is a table header only if the next line is a delimiter row).
- Reset rows leave that state empty and need no look-ahead: headings, closing fences, the last front matter line, and NONE / list / task / rule rows without an unescaped `|` (blank lines are the common case).
- Restart: just after the nearest reset row above the edit (a blank line is scanned first, so the slice cannot take its first line for front matter), or inside a fence by scanning the fence's opening line first.
- The slice is scanned with the active backend (Rust or Lua) up to a bit past the edit, and ends at the first row at/after the edit where the new and the old scan agree on the state: both reset, or both inside the same unchanged fence opener. No such row → the slice doubles, up to half the buffer.
- Splice: old rows before the slice + slice + old rows after the convergence row, shifted by the line delta (`table.move`). Marks are cleared only for the re-scanned rows; `rendered` flags of visible rows outside them move to their new row numbers; rows elsewhere keep their (moved, still correct) marks and are rendered again when they come into view.
- Full re-scan instead: on reload, when most of the buffer changed, when the change reaches past half the buffer (e.g. a new unclosed fence), when front matter may have changed (an edit inside it, or a document starting with `---`/`+++` getting a closing line), or when the bookkeeping does not add up.
- `tests/test_incremental.lua` checks scan and marks against a full scan / fresh render after every one of 2,500 random edit rounds per backend.

## Treesitter tuning (`lua/md_render/ts.lua`, see [code-blocks.md](code-blocks.md))
- Markdown highlights without `conceal_lines`: with it, Neovim 0.12's highlighter re-checks concealed lines after every change at `conceallevel >= 2`, work proportional to the buffer per keystroke.
- Code-block languages are prepared (queries compiled) only after 100 ms without a key press, one query per step; opening never waits for tree-sitter's query compiler.

## Measured (headless, Neovim 0.12.6)
- Typing 40 characters with a redraw after each (treesitter, `conceallevel=2`): 5,000-line file 1,810 ms → 3 ms; 20,000-line file 7,060 ms → 8 ms (Neovim's own time, removed by the query tuning).
- Debounced update after a one-line edit, 20,000-line file: Rust 3.8 ms → 0.13 ms, Lua 4.8 ms → 0.15 ms (full re-scan before, incremental now); line insert/delete 3.9 ms → 0.12 ms; 5,000 lines: 1.1 ms → 0.16 ms.
- Opening a file with code blocks in 35 languages (first time in the session): edit + first redraw 400 ms → 9 ms; the languages are prepared during the next ~1.5 s of idle time, the longest single step being one query (cpp highlights, ~205 ms) and only after 100 ms without input.
- 3,300-line file with 150 tables / code blocks / callouts: attach 1–2 ms (Rust), 2–5 ms (Lua); cursor move ~0.22 ms; page-down ~0.2–0.3 ms.
- 2,579-line prose file (novel.md): attach < 1 ms, cursor move ~0.05 ms, page-down ~0.06 ms.
- For comparison, render-markdown.nvim added ~2.5–6 ms per cursor move on the same files.

## Bounded state
- Per buffer: table layout cache (64), scan arrays sized to the buffer, `rendered` flags for rendered rows.
- Module-wide: language icon cache (reset at 256 entries), language-name resolution memo (256), preparation queue (each installed language at most once).

## Benchmark
- `nvim --clean --headless -l tests/bench.lua <file.md>` — attach, full re-scan, edit update, cursor moves and page-downs, Rust and Lua.

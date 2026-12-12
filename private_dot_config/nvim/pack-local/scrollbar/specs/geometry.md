# Geometry

## Measuring
- Positions are screen rows of the window's text as Neovim draws it (`nvim_win_text_height`, counted in C): a closed fold is one row, a wrapped line several, virtual lines (git-lens blame, diff filler) count with the line they sit on.
- Scroll height (VS Code's `scrollBeyondLastLine`): the total rows plus the window's rows less one (the last line can scroll to the top), never less than the window. Marks and the cursor are placed at `rows before / scroll height` of the bar.
- Rows above the view include the top line's hidden virtual lines (`topfill`) and, with `smoothscroll`, the rows of the top line scrolled off (`skipcol`).
- The cursor sits at the top of its screen row (in a wrapped line, the row it is on).

## The slider (VS Code's scrollbarState.ts)
- Needed only when the scroll height is more than the view: any file of two rows or more (it can scroll past its end); a one-line file has none.
- In one unit (images: VS Code pixels, a row being cell height / (cell width / 14); block characters: half rows): `size = round(max(min, floor(view * view / scroll height)))`, `top = round(scroll position * (view - size) / (scroll height - view))`, all inputs rounded first. `min` is 20 VS Code pixels, or one row.
- It reaches the bottom only when the last line is at the top of the view (as in VS Code); at `G` it sits a view's worth above.

## Checkpoints
- A layout pass walks the buffer once: the total rows, the rows before every 256th line (checkpoints), and the rows before every marked line.
- Scrolling counts only the rows between the old and new top line; a jump (`gg`, `G`, a search) counts from the checkpoint before the new top, at most 256 lines; the cursor counts from the top of the view. Nothing on scroll or cursor moves scales with the buffer.
- Marks changing (diagnostics, hunks, search) re-count only their lines, each from the checkpoint before it or the previous mark.

## When the layout is counted again
- The buffer or the text width changed (another buffer in the window, a resize, the number / sign column changed).
- Edits: once typing pauses for 120 ms (1 s for costly layouts); typing itself only notes the buffer.
- Options set (`wrap`, folds, ...), `VimResized`, `FocusGained`.
- Folds opened or closed in view: when nothing is pending (`SafeState`), the same top line with a different bottom line means rows changed.
- 300 ms after activity stops, the total is checked again (folds or virtual lines changed out of view) — skipped for costly layouts.
- A layout pass slower than 8 ms is costly (huge or wrapped buffers): it skips the idle check and waits for the longer typing pause.

## Costs (tests/test_perf.lua budgets, median)
- Scroll one line, cursor move: under 0.5 ms, any size.
- Jump far: under 0.5 ms without wrap, 1 ms with.
- Layout pass: 10k lines with 2000 marks under 8 ms without wrap, 18 ms with; 100k lines under 15 ms without wrap, 80 ms with (costly).
- Marks changed (2000 marks, 10k lines): under 8 ms without wrap, 12 ms with.
- Edit hook per keystroke: under 0.1 ms. One search slice: under 12 ms.
- No Rust: the counting is Neovim's own C; the Lua around it is within budget.

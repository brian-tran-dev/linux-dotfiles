# Sticky scroll

pack-local/sticky-scroll (own plugin; details: [../pack-local/sticky-scroll/specs/index.md](../pack-local/sticky-scroll/specs/index.md)).

## What it shows
- VS Code's sticky scroll: while you scroll through a function, class, heading or block, its first line stays at the top of the window, one row per level (up to 5, and never more than a quarter of the window). A scope's line goes away when its closing line comes up to it.
- The lines are the buffer itself, highlighted as the text (treesitter, LSP, md-render), with the window's line numbers (relative ones too) and a thin shadow line under the last one.
- Scopes come from aerial's symbols (the ones the breadcrumb shows: functions, methods, classes, markdown headings, ...), else treesitter's folds, else indentation. `:StickyScrollInfo` says which.
- The cursor is never left under them: scrolling (wheel, CTRL-E, CTRL-D, `<C-j>`) moves it down below them, `k` / jumps scroll the view up instead, `zt` puts the line right below them.
- File and help windows only: not floats, terminals, pickers, trees, dashboards or diff-view's diff panes.

## Keys and commands
- `<leader>th` / `:StickyScrollToggle`: off everywhere, or on again.
- `<leader>gs`: pick a sticky line (`k` / `j`, `<CR>` jumps there, `<Esc>` leaves).
- `:StickyScrollInfo`: on or off, the lines shown in this window and where its scopes come from.

## Config
- `lua/plugins/sticky-scroll.lua`: `require("sticky_scroll").setup({ enabled = true, max_lines = 5 })`. Options: `models`, `exclude_filetypes`. `vim.b.sticky_scroll = false` / `vim.w.sticky_scroll = false` turns it off for a buffer / window.
- Colours: `StickyScroll`, `StickyScrollLineNumber`, `StickyScrollShadow`, `StickyScrollFocus`.

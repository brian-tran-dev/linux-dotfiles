# Sticky scroll

pack-local/sticky-scroll (own plugin; details: [../pack-local/sticky-scroll/specs/index.md](../pack-local/sticky-scroll/specs/index.md)).

## What it shows
- VS Code's sticky scroll: while you scroll through a function, class, heading or block, its first line stays at the top of the window, one row per level (up to 5, and never more than a quarter of the window). A scope's line goes away when its closing line comes up to it.
- The lines are the buffer itself, highlighted as the text (treesitter, LSP, md-render) on the editor's background (in a diff, without the green / red of added / deleted lines), with the window's line numbers (relative ones too, or the window's own number column), then an icon for the line's kind (function, method, class, heading, `if` / `for` blocks, ...) as the breadcrumb shows it. Only the icon has a background of its own (`#211f21`, darker than the text).
- Scopes come from aerial's symbols (the ones the breadcrumb shows: functions, methods, classes, markdown headings, ...), else treesitter's folds, else indentation. `:StickyScrollInfo` says which.
- The cursor is never left under them: scrolling (wheel, CTRL-E, CTRL-D, `<C-j>`) moves it down below them, `k` / jumps scroll the view up instead, `zt` puts the line right below them.
- File and help windows, and diff-view's diff panes (below the pane's title, with the syntax colours but not the diff colours; each side of a side-by-side diff on its own). Not floats, terminals, pickers, trees or dashboards.

## Keys and commands
- `<leader>th` / `:StickyScrollToggle`: off everywhere, or on again.
- `<leader>gh`: go to a sticky line. None shown: nothing. One: straight there. Several: a picker asks which (top to bottom, indented by depth). (In oil buffers oil's own `<leader>gh` wins.)
- `:StickyScrollInfo`: on or off, the lines shown in this window and where its scopes come from.

## Mouse (VS Code's rules)
- Click a sticky line: the cursor goes to the clicked character; on the line number or icon, to the line's first non-blank.
- Shift+click: to the scope's end. Ctrl+click: go to definition of the clicked word.
- Other clicks, double clicks and drags on a sticky line are ignored (the text under it is not touched).
- Hover highlight only with `:set mousemoveevent` (off in this config).

## Config
- `lua/plugins/sticky-scroll.lua`: `require("sticky_scroll").setup({ enabled = true, max_lines = 5, icons = true })`, and the icons' background colour. Options: `models`, `exclude_filetypes`. `vim.b.sticky_scroll = false` / `vim.w.sticky_scroll = false` turns it off for a buffer / window.
- Colours: `StickyScroll` (the lines: the editor's), `StickyScrollLineNumber`, `StickyScrollIconBackground` (behind the icons), `StickyScrollIcon` (blocks with no kind; kinds use aerial's `Aerial<Kind>Icon`), `StickyScrollHover`.

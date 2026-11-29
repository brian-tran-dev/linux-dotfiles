# Completion

## blink.cmp
- Pinned to v1 (`vim.version.range("1.*")`); v2 is unreleased and has breaking config changes.
- Uses the prebuilt Rust fuzzy matcher (`prefer_rust_with_warning`), sorted by exact, score, sort_text.
- Config: `lua/plugins/lsp.lua`.

## Sources
- Default: lsp, buffer, path, snippets (friendly-snippets).
- SQL / MySQL / PLSQL: snippets, dadbod, buffer.
- CSS classes in HTML-like files come through the `lsp` source (nvim-html-css is an LSP); blink.compat is no longer needed.
- Command line: buffer, cmdline, path; menu auto-shows.

## Behavior
- No preselect, no auto-insert; ghost text shown together with the menu.
- Documentation auto-shows (50 ms, rounded, max height 10); signature help on trigger characters.

## Keymaps (insert)
- `<C-n>` show/next, `<C-A-n>` previous, `<C-j>`/`<C-k>` or `<Down>`/`<Up>` next/previous (or scroll signature).
- `<C-A-j>`/`<C-A-k>` scroll docs, `<C-l>` show docs, `<C-h>` hide docs.
- `<Tab>`/`<End>` select and accept, `<CR>` accept, `<Esc>` hide, `<C-c>` cancel.
- Command line: inherits the above, `<CR>` accepts and runs, `<C-c>` cancels.

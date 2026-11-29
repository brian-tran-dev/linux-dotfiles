# LSP document colors

## Built-in colors
- Neovim 0.12 enables `vim.lsp.document_color` by default; servers with a color provider (cssls, tailwindcss, lua_ls) color their own ranges, including Tailwind classes.

## Overlap
- Default: color-hl still runs in those buffers. Where both color the same text, the colors are identical (both use background + contrasting foreground), so nothing looks doubled.
- Reason for not skipping: some servers only color certain strings (lua_ls), so skipping would lose highlights that colorizer used to show (e.g. `"#403b42"` in init.lua).
- `skip_lsp_color_buffers = true` turns color-hl off in any buffer with an attached `textDocument/documentColor` client; re-evaluated on `LspAttach`/`LspDetach`.

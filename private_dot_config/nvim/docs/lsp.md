# LSP

## Stack
- Native `vim.lsp.config()` / `vim.lsp.enable()`; nvim-lspconfig only provides server definitions (`lsp/*.lua`).
- mason.nvim installs servers and tools; `<leader>pm` opens the `:Mason` panel.
- mason-tool-installer installs every server and tool listed in `lua/config/mason_tools.lua`.
- mason-lspconfig auto-enables every Mason-installed server.
- Config: `lua/plugins/lsp.lua`.

## Servers
- Installed: `lua_ls`, `html`, `ts_ls`, `tailwindcss`, `eslint`, `cssls`, `emmet_ls`, `taplo`, `rust_analyzer`, `basedpyright`, `ruff`.
- `oxlint` is enabled manually and prefers the project's `node_modules/.bin/oxlint`.
- nvim-html-css runs as an in-process LSP for CSS class/id completion, hover (`<leader>000`) and definition in HTML-like files.

## Settings
- basedpyright: workspace diagnostics, auto-import completions, strict type checking.
- tailwindcss: class functions `cn`, `cva`, `clsx`; extra class regexes for `className*` attributes/properties and `classNames` objects.

## Mason logging
- `log_level = WARN` so Mason's log does not grow with debug output.

## Keymaps
- `<leader>gd` definition, `<leader>gD` declaration, `<leader>gr` references, `<leader>gi` implementation, `<leader>gt` type definition (snacks picker).
- `<leader>rn` rename (live-rename), `<leader>la` code actions (tiny-code-action), `<leader>sd` hover docs (pretty-hover).
- `<leader>ls` document symbols.

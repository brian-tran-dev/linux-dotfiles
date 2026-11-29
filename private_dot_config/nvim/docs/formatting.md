# Formatting

## conform.nvim
- Config: `lua/plugins/formatter.lua`; `<leader>rf` formats the buffer/selection (async, LSP fallback) and reports the result.
- No format on save.

## Formatters by filetype
- Lua: stylua.
- JS/TS/JSX/TSX: first available of oxfmt (only with `.oxfmtrc.json[c]`), eslint_d (only with an ESLint config), prettier.
- HTML, CSS, SCSS, JSON, YAML, Markdown: prettier.
- JSONC: `biome-format` — runs biome from the project's `node_modules` with `check --write`, linter off.
- TOML: taplo. Typst: typstyle (`-t 4 -l 120`).

## Installation
- mason-tool-installer installs stylua, prettier, eslint_d, oxfmt, taplo, typstyle, oxlint (list: `lua/config/mason_tools.lua`).
- biome is intentionally not installed by Mason (it comes from each project).

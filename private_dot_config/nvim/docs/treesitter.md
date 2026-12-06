# Treesitter

## Parsers
- nvim-treesitter `main` branch (requires Neovim 0.12, tree-sitter CLI ≥ 0.26.1 and a C compiler).
- Parsers/queries install to `~/.local/share/nvim/site/`.
- A baseline list is installed on startup if missing (`lua/plugins/treesitter.lua`).
- On `FileType`, the buffer's parser is installed if available and highlighting is started.
- `:TSInstallCurrent` / `<leader>001` installs the parser for the current buffer.
- `:TSUpdate` runs automatically after nvim-treesitter is installed or updated.
- On startup, query folders whose symlink no longer resolves (e.g. after the plugin directory moved) are reinstalled in the background.
- md-render overrides two markdown queries (copies of the installed ones): highlights without `conceal_lines`, and injections whose code blocks wait for their language to be prepared when idle. See [markdown-and-writing.md](markdown-and-writing.md).

## Textobjects (nvim-treesitter-textobjects `main`)
- Select: `af`/`if` function, `ac`/`ic` class, `as` local scope (lookahead on).
- Move: `]m`/`[m` next/prev function start, `]M`/`[M` function end, `]]`/`[[` class start, `][`/`[]` class end.
- Move: `]o` loop, `]s` scope, `]z` fold, `]d`/`[d` conditional.

## Folding
- Treesitter folds, see [folding.md](folding.md).

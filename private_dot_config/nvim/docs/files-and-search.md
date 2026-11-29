# Files & Search

## oil.nvim (`lua/plugins/file.lua`)
- Floating file explorer anchored bottom-left: `<C-s>` (normal/visual/insert) or `<leader>se` (with preview).
- Shows size and icon columns; dotfiles shown, `..` hidden.
- In oil: `<CR>`/`<C-l>` open, `<leader>gv`/`<leader>gh` open in vertical/horizontal split, `<C-h>` parent.
- `q`/`<Esc>`/`<C-c>`/`<C-s>` close, `<leader>r` refresh, `<leader>cs` sort, `<leader>t.` hidden, `<leader>tt` trash.
- `<leader>sp`/`<C-p>` preview, `g?` help. LSP diagnostics shown per file (oil-lsp-diagnostics).
- oil handles directories; the snacks explorer does not replace netrw.

## snacks picker (`lua/plugins/finder.lua`)
- `<leader>ff` files (hidden + ignored), `<leader>fg` grep.
- `<leader>lb` buffers (`<C-d>` deletes), `<C-Tab>` recent buffers.
- `<leader>lh` help, `<leader>lj` jumps, `<leader>lk` keymaps, `<leader>lm` marks, `<leader>lq` quickfix.
- `<leader>lC` colorschemes, `<leader>l"` registers, `<leader>lp` plugin loader files.
- Picker keys: `<C-c>` close, `<C-l>` confirm, `<M-j>`/`<M-k>` scroll preview.

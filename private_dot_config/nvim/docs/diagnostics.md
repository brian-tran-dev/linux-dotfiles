# Diagnostics

## Display
- Virtual text on; floats are rounded, cursor-scoped, show the source, no header.
- Config: `lua/config/diagnostic.lua`.

## Keymaps
- `<leader>ds` show the diagnostic under the cursor in a focused float.
- `<leader>dn` / `<leader>dp` jump to next / previous diagnostic (`vim.diagnostic.jump`) and open its float.
- Inside the float: `q`, `<C-c>`, `<Esc>` close; `<leader>dn`/`<leader>dp` keep jumping.
- `<leader>ld` buffer diagnostics, `<leader>lD` all diagnostics (snacks picker).
- Statusline shows diagnostic counts (lualine section b).

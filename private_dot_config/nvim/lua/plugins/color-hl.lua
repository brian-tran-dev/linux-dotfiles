-- Highlight hex colors and color names with their own color (replaces nvim-colorizer.lua).
-- LSP-provided colors (cssls, tailwindcss, lua_ls) come from Neovim's built-in vim.lsp.document_color.
-- Source: pack-local/color-hl (specs in pack-local/color-hl/specs/index.md)
require("config.pack").add_local("color-hl")

require("color_hl").setup({})

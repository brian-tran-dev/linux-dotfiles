-- md-render: local markdown renderer (replaces render-markdown.nvim).
-- Code: pack-local/md-render/   Specs: pack-local/md-render/specs/index.md
require("config.pack").add_local("md-render")

require("md_render").setup({})

vim.keymap.set("n", "<leader>.tm", "<Cmd>MdRenderToggle<CR>", { desc = "Toggle markdown render" })

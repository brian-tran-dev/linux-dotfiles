-- LSP hover from every attached server, with doxygen/JSDoc rendered as markdown.
-- Source: pack-local/pretty-hover (specs in pack-local/pretty-hover/specs/index.md)
require("config.pack").add_local("pretty-hover")

local hover = require("pretty_hover")
hover.setup({
	max_height = 10,
	border = "rounded",
	wrap = true,
})

vim.keymap.set("n", "<leader>sd", hover.hover, { desc = "Show docs" })

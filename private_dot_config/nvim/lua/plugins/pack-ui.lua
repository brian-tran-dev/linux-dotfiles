-- pack-ui (pack-local): dashboard for the built-in vim.pack plugin manager.
-- Docs: pack-local/pack-ui/specs/index.md
require("config.pack").add_local("pack-ui")

require("pack_ui").setup({})

vim.keymap.set("n", "<leader>pp", function()
	require("pack_ui").open()
end, { desc = "Plugin Panel" })

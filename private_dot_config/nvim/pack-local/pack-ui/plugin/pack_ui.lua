vim.api.nvim_create_user_command("PackUI", function()
	require("pack_ui").open()
end, { desc = "Open the vim.pack plugin dashboard" })

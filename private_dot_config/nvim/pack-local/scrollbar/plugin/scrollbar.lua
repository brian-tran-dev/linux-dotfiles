-- Commands only (pack-local/rules/structure.md); setup happens in lua/plugins/scrollbar.lua.
vim.api.nvim_create_user_command("ScrollbarToggle", function()
	require("scrollbar").toggle()
end, { desc = "Show or hide the scrollbars" })

vim.api.nvim_create_user_command("ScrollbarInfo", function()
	vim.notify(require("scrollbar").status())
end, { desc = "Scrollbar renderer and state" })

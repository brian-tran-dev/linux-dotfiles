-- Commands only (pack-local/rules/structure.md); setup happens in lua/plugins/sticky-scroll.lua.
vim.api.nvim_create_user_command("StickyScrollToggle", function()
	require("sticky_scroll").toggle()
end, { desc = "Show or hide the sticky scroll lines" })

vim.api.nvim_create_user_command("StickyScrollInfo", function()
	vim.notify(require("sticky_scroll").info())
end, { desc = "Sticky scroll: state of the current window" })

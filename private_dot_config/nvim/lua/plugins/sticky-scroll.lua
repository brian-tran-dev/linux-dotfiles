-- sticky-scroll (pack-local): VS Code's sticky scroll. The first lines of the scopes the
-- view is inside (aerial's symbols, else treesitter folds, else indentation) stay at the
-- top of each file window, up to 5 lines and a quarter of the window.
-- Docs: pack-local/sticky-scroll/specs/index.md
require("config.pack").add_local("sticky-scroll")

require("sticky_scroll").setup({
	enabled = true,
	max_lines = 5,
	icons = true, -- aerial's icon for each line's kind, as in the breadcrumb
})

-- A background of their own, darker than the text's (sonokai shusia's bg_dim): apart
-- from the cursor line (#37343a) and diff-view's title bar (#423f46) above them.
local function colors()
	vim.api.nvim_set_hl(0, "StickyScroll", { bg = "#211f21" })
end
colors()
vim.api.nvim_create_autocmd("ColorScheme", {
	group = vim.api.nvim_create_augroup("config_sticky_scroll_colors", { clear = true }),
	callback = colors,
	desc = "sticky-scroll: its background",
})

vim.keymap.set("n", "<leader>th", "<cmd>StickyScrollToggle<cr>", { desc = "Toggle sticky header" })
-- (oil's buffer-local <leader>gh, split open, still wins in oil buffers)
vim.keymap.set("n", "<leader>gh", function()
	require("sticky_scroll").focus()
end, { desc = "Go to a sticky header line" })

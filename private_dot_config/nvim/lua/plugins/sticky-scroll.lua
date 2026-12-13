-- sticky-scroll (pack-local): VS Code's sticky scroll. The first lines of the scopes the
-- view is inside (aerial's symbols, else treesitter folds, else indentation) stay at the
-- top of each file window, up to 5 lines and a quarter of the window.
-- Docs: pack-local/sticky-scroll/specs/index.md
require("config.pack").add_local("sticky-scroll")

require("sticky_scroll").setup({
	enabled = true,
	max_lines = 5,
})

vim.keymap.set("n", "<leader>th", "<cmd>StickyScrollToggle<cr>", { desc = "Toggle sticky header" })
-- (oil's buffer-local <leader>gh, split open, still wins in oil buffers)
vim.keymap.set("n", "<leader>gh", function()
	require("sticky_scroll").focus()
end, { desc = "Go to a sticky header line" })

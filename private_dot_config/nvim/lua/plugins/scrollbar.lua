-- scrollbar (pack-local): a visual scrollbar in each file window and diff-view diff pane,
-- with marks for diagnostics, git changes, search matches and the cursor. Kitty images
-- where the terminal supports them, block characters elsewhere.
-- Docs: pack-local/scrollbar/specs/index.md
require("config.pack").add_local("scrollbar")

require("scrollbar").setup({
	-- off in Neovide (user's choice, 2026-12-13); <leader>ts still turns it on there
	enabled = not vim.g.neovide,
	renderer = "auto",
})

vim.keymap.set("n", "<leader>ts", "<cmd>ScrollbarToggle<cr>", { desc = "Toggle scrollbar" })

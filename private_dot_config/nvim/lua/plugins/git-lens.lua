-- git-lens (pack-local): blame above each function/class/method and above the cursor line.
-- Docs: pack-local/git-lens/specs/index.md
require("config.pack").add_local("git-lens")

require("git_lens").setup({
	enabled = true,
	max_lines = 20000,
	debounce_ms = 150,
})

vim.keymap.set("n", "<leader>tb", function()
	require("git_lens").toggle()
end, { desc = "Toggle git blame" })

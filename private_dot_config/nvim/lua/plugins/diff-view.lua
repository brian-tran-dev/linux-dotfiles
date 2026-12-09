-- diff-view: git diff / conflict / file-history views (replaces codediff.nvim).
-- Code: pack-local/diff-view/   Specs: pack-local/diff-view/specs/index.md
-- Commands: :diffCommit :diffConflict :diffLog :diffToggle (lowercase names expand).
require("config.pack").add_local("diff-view")

require("diff_view").setup({})

vim.keymap.set("n", "<leader>rv", "<Cmd>DiffToggle<CR>", { desc = "Diff: hide / restore the session" })

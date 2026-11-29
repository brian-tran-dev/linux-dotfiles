-- Must be set before vim-dadbod-ui loads.
vim.g.db_ui_use_nerd_fonts = 1
vim.g.db_ui_save_location = vim.fn.stdpath("data") .. "/dadbod_ui"

require("config.pack").add({
	"tpope/vim-dadbod",
	"kristijanhusak/vim-dadbod-completion", -- blink.cmp source "dadbod" (see lsp.lua)
	"kristijanhusak/vim-dadbod-ui",
})

vim.keymap.set("n", "<leader>dd", "<Cmd>DBUIToggle<CR>", { desc = "DBUI Toggle" })
vim.keymap.set("n", "<leader>dw", "<Plug>(DBUI_SaveQuery)", { desc = "DBUI Save Query" })

require("config.pack").add({
	"tpope/vim-repeat",
	"ggandor/leap.nvim",
	{ "kylechui/nvim-surround", version = vim.version.range("3.*") },
	"wellle/targets.vim",
})

vim.keymap.set({ "n", "x", "o" }, "s", "<Plug>(leap)", { desc = "Leap current window" })
vim.keymap.set("n", "S", "<Plug>(leap-from-window)", { desc = "Leap other windows" })

require("nvim-surround").setup({})

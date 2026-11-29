require("config.pack").add({
	"windwp/nvim-ts-autotag",
	"m4xshen/autoclose.nvim",
})

-- Auto close / rename HTML-like tags.
require("nvim-ts-autotag").setup({
	opts = {
		enable_close = true, -- Auto close tags
		enable_rename = false, -- Auto rename pairs of tags
		enable_close_on_slash = false, -- Auto close on trailing </
	},
	per_filetype = {
		["html"] = {
			enable_close_on_slash = true,
			enable_rename = true,
		},
	},
})

-- Auto close brackets and quotes.
require("autoclose").setup({})

require("config.pack").add({
	"nvim-tree/nvim-web-devicons",
	"nvim-mini/mini.icons",
	"stevearc/oil.nvim",
	"JezerM/oil-lsp-diagnostics.nvim",
})

require("mini.icons").setup({})

require("oil").setup({
	columns = { "size", "icon" },
	view_options = {
		show_hidden = true,

		-- This function defines what is considered a "hidden" file
		is_hidden_file = function(name)
			return name:match("^%.") ~= nil
		end,

		is_always_hidden = function(name)
			return name == ".."
		end,
	},
	float = {
		border = "rounded",
		max_width = 0,
		max_height = 10,
		preview_split = "right",
		override = function(conf)
			return vim.tbl_deep_extend("force", conf, {
				relative = "editor",
				anchor = "SW",
				row = 0,
				col = 0,
			})
		end,
	},
	preview_win = {
		update_on_cursor_moved = true,
		-- How to open the preview window "load"|"scratch"|"fast_scratch"
		preview_method = "fast_scratch",
		-- A function that returns true to disable preview on a file e.g. to avoid lag
		disable_preview = function()
			return false
		end,
	},
	use_default_keymaps = false,
	keymaps = {
		["g?"] = { "actions.show_help", mode = "n" },
		["<C-l>"] = "actions.select",
		["<Enter>"] = "actions.select",
		["<leader>gv"] = { "actions.select", opts = { vertical = true } },
		["<leader>gh"] = { "actions.select", opts = { horizontal = true } },
		["<C-c>"] = { "actions.close", mode = { "n", "i", "v" } },
		["<ESC>"] = { "actions.close", mode = "n" },
		["q"] = { "actions.close", mode = "n" },
		["<C-s>"] = { "actions.close", mode = { "n", "i", "v" } },
		["<leader>r"] = "actions.refresh",
		["<C-h>"] = { "actions.parent", mode = "n" },
		["<leader>cs"] = { "actions.change_sort", mode = "n" },
		["<leader>t."] = { "actions.toggle_hidden", mode = "n" },
		["<leader>tt"] = { "actions.toggle_trash", mode = "n" },
		["<leader>sp"] = { "actions.preview", opts = { split = "belowright", vertical = true } },
		["<C-p>"] = { "actions.preview", opts = { split = "belowright", vertical = true } },
	},
})

require("oil-lsp-diagnostics").setup({})

vim.keymap.set("n", "<leader>se", function()
	require("oil").open_float(nil, { preview = { vertical = true, split = "aboveleft" } })
end, { desc = "File Explorer" })
vim.keymap.set({ "n", "v", "i" }, "<C-s>", function()
	require("oil").open_float()
end, { desc = "File Explorer" })

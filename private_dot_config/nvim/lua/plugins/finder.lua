require("config.pack").add({ "folke/snacks.nvim" })

require("snacks").setup({
	-- vim.ui.input (replaces dressing.nvim); vim.ui.select uses the picker (picker.ui_select).
	input = { enabled = true },
	picker = {
		ui_select = true,
		win = {
			-- input window
			input = {
				keys = {
					["<C-c>"] = { "close", mode = { "i", "n" } },
					["<C-l>"] = { "confirm", mode = { "n", "i" } },
					["<M-j>"] = { "preview_scroll_down", mode = { "i", "n" } },
					["<M-k>"] = { "preview_scroll_up", mode = { "i", "n" } },
				},
			},
			list = {
				keys = {
					["<C-c>"] = "close",
					["<C-l>"] = "confirm",
				},
			},
		},
	},
	-- oil.nvim stays the directory handler.
	explorer = { replace_netrw = false },
})

local map = vim.keymap.set
local buffer_keys = { input = { keys = { ["<c-d>"] = { "bufdelete", mode = { "n", "i" } } } } }

-- Find
map("n", "<leader>fg", function()
	Snacks.picker.grep()
end, { desc = "Find Grep" })
map("n", "<leader>ff", function()
	Snacks.picker.files({ hidden = true, ignored = true })
end, { desc = "Find Files" })

-- List
map("n", "<leader>lb", function()
	Snacks.picker.buffers({ win = buffer_keys })
end, { desc = "Buffers" })
map({ "n", "i", "v" }, "<C-Tab>", function()
	Snacks.picker.buffers({ current = false, sort_lastused = true, win = buffer_keys })
end, { desc = "Buffers" })
map("n", "<leader>ld", function()
	Snacks.picker.diagnostics_buffer()
end, { desc = "Buffer Diagnostics" })
map("n", "<leader>lD", function()
	Snacks.picker.diagnostics()
end, { desc = "All Diagnostics" })
map("n", "<leader>lh", function()
	Snacks.picker.help()
end, { desc = "Help Pages" })
map("n", "<leader>lj", function()
	Snacks.picker.jumps()
end, { desc = "Jumps" })
map("n", "<leader>lk", function()
	Snacks.picker.keymaps()
end, { desc = "Keymaps" })
map("n", "<leader>lm", function()
	Snacks.picker.marks()
end, { desc = "Marks" })
map("n", "<leader>lp", function()
	-- Plugin loaders and pack-local plugins (replaces Snacks.picker.lazy).
	local config = vim.fn.stdpath("config")
	Snacks.picker.files({
		title = "Plugin Specs",
		cwd = config,
		dirs = { "lua/plugins", "pack-local" },
		exclude = { "*.so", "lib/*" },
	})
end, { desc = "Search for Plugin Spec" })
map("n", "<leader>lq", function()
	Snacks.picker.qflist()
end, { desc = "Quickfix List" })
map("n", "<leader>lC", function()
	Snacks.picker.colorschemes()
end, { desc = "Colorschemes" })
map("n", "<leader>ls", function()
	Snacks.picker.lsp_symbols()
end, { desc = "LSP Symbols" })
map("n", '<leader>l"', function()
	Snacks.picker.registers()
end, { desc = "Registers" })

-- LSP
map("n", "<leader>gd", function()
	Snacks.picker.lsp_definitions()
end, { desc = "Definition" })
map("n", "<leader>gD", function()
	Snacks.picker.lsp_declarations()
end, { desc = "Declaration" })
map("n", "<leader>gr", function()
	Snacks.picker.lsp_references()
end, { nowait = true, desc = "References" })
map("n", "<leader>gi", function()
	Snacks.picker.lsp_implementations()
end, { desc = "Implementation" })
map("n", "<leader>gt", function()
	Snacks.picker.lsp_type_definitions()
end, { desc = "Type Definition" })

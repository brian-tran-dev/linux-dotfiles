require("config.pack").add({ "folke/which-key.nvim" })

require("which-key").setup({
	preset = "classic",

	-- Only show mappings for these prefixes.
	filter = function(mapping)
		-- Spec entries (groups) arrive un-normalized as "<leader>x"; expand first,
		-- otherwise every group is filtered out and shows as "+N keymaps".
		local lhs = mapping.lhs:gsub("^<[Ll]eader>", vim.g.mapleader or "\\"):gsub("^<[Ss]pace>", " ")
		local c = lhs:sub(1, 1)
		return c == " " or c == "'" or c == '"' or c == "g" or c == "q" or c == ";"
	end,

	-- Top-level groups: short label + icon. Nested groups: label only.
	spec = {
		{ "<leader>;", group = "Cmd", icon = { icon = "", color = "azure" } },
		{ "<leader>.", group = "Filetype", icon = { icon = "󰈙", color = "cyan" } },
		{ "<leader>b", group = "Buffer", icon = { icon = "󰓩", color = "blue" } },
		{ "<leader>c", group = "Conflict", icon = { icon = "", color = "red" } },
		{ "<leader>d", group = "Diag/DB", icon = { icon = "", color = "orange" } },
		{ "<leader>f", group = "Find", icon = { icon = "", color = "green" } },
		{ "<leader>g", group = "Goto", icon = { icon = "󰁔", color = "purple" } },
		{ "<leader>i", group = "Prev", icon = { icon = "", color = "grey" } },
		{ "<leader>o", group = "Next", icon = { icon = "", color = "grey" } },
		{ "<leader>l", group = "List", icon = { icon = "", color = "yellow" } },
		{ "<leader>p", group = "Panel", icon = { icon = "󰕮", color = "cyan" } },
		{ "<leader>q", group = "Quit", icon = { icon = "󰈆", color = "red" } },
		{ "<leader>r", group = "Refactor", icon = { icon = "󰑕", color = "orange" } },
		{ "<leader>s", group = "Show", icon = { icon = "", color = "azure" } },
		{ "<leader>t", group = "Toggle", icon = { icon = "", color = "green" } },
		{ "<leader>w", group = "Write", icon = { icon = "", color = "blue" } },
		-- Nested groups: label only, no icon.
		{ "<leader>.t", group = "Toggle", icon = { icon = "" } },
		-- Internal mappings (<leader>000, <leader>001).
		{ "<leader>0", group = "Internal", hidden = true },
	},
})

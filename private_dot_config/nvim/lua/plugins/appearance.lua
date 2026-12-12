require("config.pack").add({
	"sainnhe/sonokai",
	"lukas-reineke/indent-blankline.nvim",
	"nvim-tree/nvim-web-devicons",
	"onsails/lspkind.nvim",
	"stevearc/aerial.nvim",
	"nvim-lualine/lualine.nvim",
	"folke/twilight.nvim",
	"karb94/neoscroll.nvim",
})

-- Colorscheme ---------------------------------------------------------------
vim.g.sonokai_style = "shusia"
vim.cmd.colorscheme("sonokai")

-- Indent guides -------------------------------------------------------------
-- 'list' is on for the « / » markers with tabs shown as blanks (init.lua): give tabs
-- the guide character, else ibl would draw listchars' blank tab. No underline on the
-- first and last line of the scope; its guide is still highlighted.
require("ibl").setup({
	indent = { tab_char = "▎" },
	scope = { show_start = false, show_end = false },
})

-- Symbols outline (also feeds the lualine breadcrumb) -----------------------
require("aerial").setup({
	layout = {
		max_width = { 40, 0.2 },
	},
})

-- Statusline ----------------------------------------------------------------
local function breadcrumb()
	local symbols = require("aerial").get_location(true)
	local num_symbols = #symbols
	if num_symbols == 0 then
		return ""
	end

	local sep = " › "
	-- Icon and text each get the aerial highlight for their symbol kind.
	local function format_item(s)
		local kind = s.kind or ""
		local hl_icon = "Aerial" .. kind .. "Icon"
		local hl_text = "Aerial" .. kind
		return string.format("%%#%s#%s%%* %%#%s#%s%%*", hl_icon, s.icon or "", hl_text, s.name or "")
	end

	-- First symbol + … + last symbol when nested deeper than two levels.
	if num_symbols > 2 then
		return format_item(symbols[1]) .. sep .. "…" .. sep .. format_item(symbols[num_symbols])
	end
	local parts = {}
	for _, s in ipairs(symbols) do
		parts[#parts + 1] = format_item(s)
	end
	return table.concat(parts, sep)
end

-- Macro recording status from the pack-local macro-slots plugin.
local function macro(fn)
	return function()
		local ok, slots = pcall(require, "macro_slots")
		return ok and slots[fn]() or ""
	end
end

require("lualine").setup({
	options = {
		refresh = {
			-- lualine's default; macro-slots asks for an immediate refresh when its state changes.
			statusline = 1000,
		},
	},
	sections = {
		lualine_a = {
			{
				"mode",
				fmt = function(str)
					return str:sub(1, 1)
				end,
			},
		},
		lualine_b = { "diagnostics" },
		lualine_c = {
			{
				"filename",
				file_status = true,
				path = 1,
				shorting_target = 40,
			},
			{ breadcrumb },
		},
		lualine_x = {},
		lualine_y = {
			{ macro("recordingStatus"), color = { fg = "#ff9e64" } },
			{ macro("displaySlots"), color = { fg = "#e3e1e4" } },
			"encoding",
			"filetype",
		},
		lualine_z = {
			{
				"location",
				fmt = function(str)
					return vim.trim(str)
				end,
			},
			"selectioncount",
		},
	},
})

-- Focus mode ----------------------------------------------------------------
require("twilight").setup()
vim.keymap.set("n", "<leader>tf", "<Cmd>Twilight<CR>", { desc = "Toggle focus mode" })

-- Smooth scrolling ----------------------------------------------------------
local neoscroll = require("neoscroll")
neoscroll.setup({ mappings = {} })
vim.keymap.set({ "n", "i" }, "<C-j>", function()
	neoscroll.scroll(1, { duration = 1 })
end, { desc = "Scroll down" })
vim.keymap.set({ "n", "i" }, "<C-k>", function()
	neoscroll.scroll(-1, { duration = 1 })
end, { desc = "Scroll up" })

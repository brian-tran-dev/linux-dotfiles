-- Default options for md-render. Override any of these via require("md_render").setup({...}).
return {
	enabled = true,
	filetypes = { "markdown" },
	-- Re-scan / re-layout this long after the last edit (ms).
	debounce_ms = 120,
	-- Extra rows rendered above and below the visible window.
	margin = 20,
	-- Show raw text on the cursor line (tables keep their padding, using raw widths).
	anti_conceal = true,
	-- conceallevel set on markdown windows while rendering (restored on disable).
	conceallevel = 2,

	heading = {
		icons = { "󰲡 ", "󰲣 ", "󰲥 ", "󰲧 ", "󰲩 ", "󰲫 " },
	},
	bullet = {
		icons = { "●", "○", "◆", "◇" },
	},
	checkbox = {
		-- state char -> icon + highlight (the "- [x]" text is concealed)
		states = {
			[" "] = { icon = "󰄱", hl = "MdRenderUnchecked" },
			["."] = { icon = "󰄱", hl = "MdRenderUnchecked" },
			["x"] = { icon = "󰱒", hl = "MdRenderChecked" },
			["X"] = { icon = "󰱒", hl = "MdRenderChecked" },
			["o"] = { icon = "󰱒", hl = "MdRenderChecked" },
			["-"] = { icon = "󰥔", hl = "MdRenderTodo" },
		},
	},
	code = {
		-- Use mini.icons / nvim-web-devicons for the language label when installed.
		language_icons = true,
	},
	quote = { icon = "▋" },
	table = {
		-- Character md-render adds to pad table cells (display width 1, else "_").
		-- Delimiter rows are padded with "-". Colours: MdRenderTablePad / MdRenderTableDelim.
		pad_char = "_",
	},
	hr = { char = "─", width = 400 },
	link = {
		-- Both icons must have the same display width (table alignment counts it).
		icon = "󰌹 ",
		image = "󰥶 ",
	},
	callouts = {
		[1] = { icon = "󰋽", hl = "MdRenderNote" },
		[2] = { icon = "󰌶", hl = "MdRenderTip" },
		[3] = { icon = "󰅾", hl = "MdRenderImportant" },
		[4] = { icon = "󰀪", hl = "MdRenderWarning" },
		[5] = { icon = "󰳦", hl = "MdRenderCaution" },
		[6] = { icon = "󰨸", hl = "MdRenderNote" },
		[7] = { icon = "󰋽", hl = "MdRenderNote" },
		[8] = { icon = "󰗡", hl = "MdRenderNote" },
		[9] = { icon = "󰄬", hl = "MdRenderTip" },
		[10] = { icon = "󰘥", hl = "MdRenderWarning" },
		[11] = { icon = "󰅖", hl = "MdRenderCaution" },
		[12] = { icon = "󱐌", hl = "MdRenderCaution" },
		[13] = { icon = "󰨰", hl = "MdRenderCaution" },
		[14] = { icon = "󰉹", hl = "MdRenderImportant" },
		[15] = { icon = "󱆨", hl = "MdRenderQuote" },
	},
}

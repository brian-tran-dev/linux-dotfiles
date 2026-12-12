-- Colours (specs/rendering.md "Colours"), as VS Code's: each part has a group the user
-- or a colour scheme can set (its foreground is the colour), defaulting to the
-- scheme's own groups, and VS Code's opacity for that part (the slider, the border,
-- errors, git changes, search matches and the cursor are see-through, so what is
-- under them shows). The editor background (Normal) is the bar's background.
local api = vim.api

local M = {}

M.GROUP = {
	thumb = "ScrollbarThumb", -- scrollbarSlider.background
	border = "ScrollbarBorder", -- editorOverviewRuler.border
	error = "ScrollbarError", -- editorOverviewRuler.errorForeground
	warn = "ScrollbarWarn", -- editorOverviewRuler.warningForeground
	info = "ScrollbarInfo", -- editorOverviewRuler.infoForeground
	add = "ScrollbarGitAdd", -- editorOverviewRuler.addedForeground
	change = "ScrollbarGitChange", -- editorOverviewRuler.modifiedForeground
	delete = "ScrollbarGitDelete", -- editorOverviewRuler.deletedForeground
	search = "ScrollbarSearch", -- editorOverviewRuler.findMatchForeground
	cursor = "ScrollbarCursor", -- editorCursor.foreground
}

--- VS Code's opacity per part (from its default colours); opaque where not listed
M.ALPHA = {
	thumb = 0x66 / 255, -- #79797966
	border = 0x4d / 255, -- #7f7f7f4d
	error = 0.7, -- rgba(255, 18, 18, 0.7)
	add = 0.6, -- editorGutter.*Background at 0.6
	change = 0.6,
	delete = 0.6,
	search = 0x7e / 255, -- #d186167e
	cursor = 0.7, -- the cursor's colour at 0.7
}

local LINKS = {
	error = "DiagnosticError",
	warn = "DiagnosticWarn",
	info = "DiagnosticInfo",
	add = "GitSignsAdd",
	change = "GitSignsChange",
	delete = "GitSignsDelete",
}
-- when a linked group has no colour (gitsigns not loaded yet, ...)
local FALLBACK_GROUP = { add = "Added", change = "Changed", delete = "Removed" }
-- VS Code's own default colours (dark themes; LIGHT_RGB for light ones)
local FALLBACK_RGB = {
	thumb = 0x797979,
	border = 0x7f7f7f,
	error = 0xff1212,
	warn = 0xcca700,
	info = 0x3794ff,
	add = 0x487e02,
	change = 0x1b81a8,
	delete = 0xf14c4c,
	search = 0xd18616,
	cursor = 0xaeafad,
}
local LIGHT_RGB = { thumb = 0x646464, cursor = 0x000000 }

local function get(name, attr)
	local ok, h = pcall(api.nvim_get_hl, 0, { name = name, link = false })
	return ok and h and h[attr] or nil
end

local function light()
	return vim.o.background == "light"
end

--- Default groups (only where neither the user nor the colour scheme set one).
function M.define_defaults()
	local lt = light()
	api.nvim_set_hl(0, M.GROUP.thumb, { fg = lt and LIGHT_RGB.thumb or FALLBACK_RGB.thumb, default = true })
	api.nvim_set_hl(0, M.GROUP.border, { fg = FALLBACK_RGB.border, default = true })
	api.nvim_set_hl(0, M.GROUP.search, { fg = get("Search", "bg") or FALLBACK_RGB.search, default = true })
	-- the cursor's colour: a GUI's cursor (Cursor's background), else the text's
	local cursor = get("Cursor", "bg") or get("Normal", "fg") or (lt and LIGHT_RGB.cursor or FALLBACK_RGB.cursor)
	api.nvim_set_hl(0, M.GROUP.cursor, { fg = cursor, default = true })
	for kind, target in pairs(LINKS) do
		api.nvim_set_hl(0, M.GROUP[kind], { link = target, default = true })
	end
	api.nvim_set_hl(0, "ScrollbarFloat", { link = "Normal", default = true })
end

--- { kind = rgb } read from the groups now.
function M.colors()
	local out = {}
	for kind, group in pairs(M.GROUP) do
		out[kind] = get(group, "fg")
			or (FALLBACK_GROUP[kind] and get(FALLBACK_GROUP[kind], "fg"))
			or (light() and LIGHT_RGB[kind])
			or FALLBACK_RGB[kind]
	end
	return out
end

local function rgba(rgb, a)
	return { bit.rshift(rgb, 16), bit.band(bit.rshift(rgb, 8), 0xff), bit.band(rgb, 0xff), a }
end
M.rgba = rgba

M.cell_groups = {}

--- Re-read the colours into the palette: { kind = { r, g, b, alpha 0..1 } }, plus
--- `background` (the editor's, an rgb number; nil when the terminal's shows) and
--- `base` (what see-through parts are mixed with: the background, else a guess).
--- Returns a key that changes when any colour does.
function M.refresh()
	M.define_defaults()
	local c = M.colors()
	local palette, key = {}, {}
	for kind, rgb in pairs(c) do
		palette[kind] = rgba(rgb, M.ALPHA[kind] or 1)
		key[#key + 1] = kind .. rgb
	end
	local bg = get("ScrollbarFloat", "bg")
	palette.background = bg
	palette.base = bg or (light() and 0xffffff or 0x1e1e1e)
	key[#key + 1] = "bg" .. tostring(bg)
	M.palette = palette
	M.cell_groups = {}
	table.sort(key)
	M.key = table.concat(key, ",")
	return M.key
end

--- `c` ({ r, g, b, alpha }) painted over the colour `base` (rgb), at `strength`
--- (default 1): the colour seen.
function M.over(c, base, strength)
	local a = c[4] * (strength or 1)
	local br, bgc, bb = bit.rshift(base, 16), bit.band(bit.rshift(base, 8), 0xff), bit.band(base, 0xff)
	local r = math.floor(c[1] * a + br * (1 - a) + 0.5)
	local g = math.floor(c[2] * a + bgc * (1 - a) + 0.5)
	local b = math.floor(c[3] * a + bb * (1 - a) + 0.5)
	return r * 65536 + g * 256 + b
end

--- A private group for a block-character cell: exact colours (blend = 0), made once
--- per colour pair (again after a colour scheme change).
function M.cell_group(fg, bg)
	local name = ("ScrollbarCell%06x%s"):format(fg, bg and ("%06x"):format(bg) or "")
	if not M.cell_groups[name] then
		api.nvim_set_hl(0, name, { fg = fg, bg = bg, blend = 0 })
		M.cell_groups[name] = true
	end
	return name
end

return M

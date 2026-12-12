-- Colours (specs/rendering.md "Colours"). Each part of the bar has a group the user
-- or a colour scheme can set (its foreground is the colour), defaulting to the scheme's
-- own groups. The renderers use private copies with blend = 0: the bar's float has
-- winblend 100 (a cell left without a group shows the text, not a background block),
-- and blend = 0 keeps drawn cells (and the image id in a placeholder's colour) exact.
local api = vim.api

local M = {}

M.GROUP = {
	track = "ScrollbarTrack",
	thumb = "ScrollbarThumb",
	error = "ScrollbarError",
	warn = "ScrollbarWarn",
	info = "ScrollbarInfo",
	hint = "ScrollbarHint",
	add = "ScrollbarGitAdd",
	change = "ScrollbarGitChange",
	delete = "ScrollbarGitDelete",
	search = "ScrollbarSearch",
	cursor = "ScrollbarCursor",
}

local LINKS = {
	error = "DiagnosticError",
	warn = "DiagnosticWarn",
	info = "DiagnosticInfo",
	hint = "DiagnosticHint",
	add = "GitSignsAdd",
	change = "GitSignsChange",
	delete = "GitSignsDelete",
	cursor = "CursorLineNr",
}
-- when a linked group has no colour (gitsigns not loaded yet, ...)
local FALLBACK_GROUP = { add = "Added", change = "Changed", delete = "Removed", cursor = "Normal" }
local FALLBACK_RGB = {
	track = 0x3a3a3a,
	thumb = 0x808080,
	error = 0xff5f5f,
	warn = 0xffaf00,
	info = 0x5fafff,
	hint = 0xaf87ff,
	add = 0x87d75f,
	change = 0x5fafff,
	delete = 0xff5f5f,
	search = 0xd7d75f,
	cursor = 0xffffff,
}
-- image opacity per part (default opaque)
local ALPHA = {}

local function get(name, attr)
	local ok, h = pcall(api.nvim_get_hl, 0, { name = name, link = false })
	return ok and h and h[attr] or nil
end

--- Default groups (only where neither the user nor the colour scheme set one).
function M.define_defaults()
	local thumb = get("PmenuThumb", "bg") or get("NonText", "fg") or FALLBACK_RGB.thumb
	api.nvim_set_hl(0, M.GROUP.thumb, { fg = thumb, default = true })
	local track = get("PmenuSbar", "bg") or get("CursorLine", "bg") or FALLBACK_RGB.track
	api.nvim_set_hl(0, M.GROUP.track, { fg = track, default = true })
	api.nvim_set_hl(0, M.GROUP.search, { fg = get("Search", "bg") or get("Search", "fg") or FALLBACK_RGB.search, default = true })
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
			or FALLBACK_RGB[kind]
	end
	return out
end

local function cell_name(kind, on_thumb)
	return "ScrollbarCell" .. kind:sub(1, 1):upper() .. kind:sub(2) .. (on_thumb and "OnThumb" or "")
end
M.cell_name = cell_name

--- Re-read the colours: private cell groups and the image palette. Returns a key
--- that changes when any colour does.
function M.refresh()
	M.define_defaults()
	local c = M.colors()
	local key = {}
	for kind, rgb in pairs(c) do
		-- a cell's colour on the track, or on the thumb
		api.nvim_set_hl(0, cell_name(kind, false), { fg = rgb, bg = c.track, blend = 0 })
		api.nvim_set_hl(0, cell_name(kind, true), { fg = rgb, bg = c.thumb, blend = 0 })
		key[#key + 1] = kind .. rgb
	end
	local palette = {}
	for kind, rgb in pairs(c) do
		palette[kind] = { bit.rshift(rgb, 16), bit.band(bit.rshift(rgb, 8), 0xff), bit.band(rgb, 0xff), ALPHA[kind] or 255 }
	end
	M.palette = palette
	table.sort(key)
	M.key = table.concat(key, ",")
	return M.key
end

return M

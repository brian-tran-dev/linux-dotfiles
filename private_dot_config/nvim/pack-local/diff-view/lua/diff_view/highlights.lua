-- Highlight groups for diff-view. Defaults are derived from the colour scheme and
-- re-applied on ColorScheme; all use `default = true`, so nvim_set_hl overrides win.
local api = vim.api

local M = {}

local function get(name, key)
	local ok, hl = pcall(api.nvim_get_hl, 0, { name = name, link = false })
	if ok and hl and hl[key] then
		return hl[key]
	end
end

local function rgb(n)
	return math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256
end

--- Mix colour `a` into `b` by `t` (0 = b, 1 = a).
local function blend(a, b, t)
	local ar, ag, ab = rgb(a)
	local br, bg, bb = rgb(b)
	local function mix(x, y)
		return math.floor(x * t + y * (1 - t) + 0.5)
	end
	return ("#%02x%02x%02x"):format(mix(ar, br), mix(ag, bg), mix(ab, bb))
end

local function hex(n)
	return ("#%06x"):format(n)
end

function M.colors()
	local dark = vim.o.background ~= "light"
	local bg = get("Normal", "bg") or (dark and 0x1a1b26 or 0xffffff)
	local fg = get("Normal", "fg") or (dark and 0xc0caf5 or 0x1f2328)
	local green = get("Added", "fg") or get("DiagnosticOk", "fg") or 0x3fb950
	local red = get("Removed", "fg") or get("DiagnosticError", "fg") or 0xf85149
	local blue = get("Changed", "fg") or get("DiagnosticInfo", "fg") or 0x58a6ff
	local yellow = get("DiagnosticWarn", "fg") or 0xd29922
	return {
		bg = bg,
		fg = fg,
		green = green,
		red = red,
		blue = blue,
		yellow = yellow,
		add = blend(green, bg, 0.16),
		add_text = blend(green, bg, 0.36),
		del = blend(red, bg, 0.16),
		del_text = blend(red, bg, 0.36),
		change = blend(blue, bg, 0.16),
		ours = blend(green, bg, 0.14),
		theirs = blend(blue, bg, 0.14),
		base = blend(fg, bg, 0.06),
		marker = blend(fg, bg, 0.14),
		marked = blend(green, bg, 0.22),
		sticky = blend(fg, bg, 0.08),
	}
end

function M.apply()
	local c = M.colors()
	local function set(name, val)
		val.default = true
		api.nvim_set_hl(0, name, val)
	end
	-- diff
	set("DiffViewAdd", { bg = c.add })
	set("DiffViewAddText", { bg = c.add_text })
	set("DiffViewDelete", { bg = c.del })
	set("DiffViewDeleteText", { bg = c.del_text })
	set("DiffViewDeleteNr", { fg = hex(c.red), bg = c.del })
	set("DiffViewCursorMirror", { link = "CursorLine" })
	-- connectors (bands are drawn with block characters: fg is the band colour)
	set("DiffViewConnectorAdd", { fg = c.add_text })
	set("DiffViewConnectorDelete", { fg = c.del_text })
	set("DiffViewConnectorChange", { fg = blend(c.blue, c.bg, 0.36) })
	-- conflicts
	set("DiffViewOurs", { bg = c.ours })
	set("DiffViewTheirs", { bg = c.theirs })
	set("DiffViewBase", { bg = c.base, fg = blend(c.fg, c.bg, 0.6) })
	set("DiffViewMarker", { bg = c.marker, bold = true })
	set("DiffViewActions", { link = "Comment" })
	-- tree
	set("DiffViewStatusStaged", { fg = hex(c.green) })
	set("DiffViewStatusUnstaged", { fg = hex(c.red) })
	set("DiffViewStatusUntracked", { fg = hex(c.red) })
	set("DiffViewStatusConflict", { fg = hex(c.yellow) })
	set("DiffViewResolved", { fg = hex(c.green) })
	set("DiffViewDir", { link = "Directory" })
	set("DiffViewOldPath", { link = "Comment" })
	set("DiffViewCount", { link = "Comment" })
	set("DiffViewCountAdd", { fg = hex(c.green) })
	set("DiffViewCountDelete", { fg = hex(c.red) })
	set("DiffViewTitle", { link = "Title" })
	set("DiffViewDim", { link = "Comment" })
	-- marks
	set("DiffViewMarked", { bg = c.marked })
	set("DiffViewMarkedPartial", { bg = c.marked })
	-- sticky header
	set("DiffViewSticky", { bg = c.sticky })
	set("DiffViewStickySeparator", { bg = c.sticky, underline = true, sp = blend(c.fg, c.bg, 0.4) })
	set("DiffViewStickyPath", { link = "Directory" })
	set("DiffViewStickySlash", { fg = hex(c.yellow), bold = true })
	-- folder summary bars
	set("DiffViewBarAdd", { fg = hex(c.green), bg = hex(c.green) })
	set("DiffViewBarDelete", { fg = hex(c.red), bg = hex(c.red) })
	-- history list
	set("DiffViewLogHash", { link = "Identifier" })
	set("DiffViewLogAuthor", { link = "String" })
	set("DiffViewLogDate", { link = "Comment" })
	set("DiffViewLogBranch", { link = "Function" })
	-- copy modal
	set("DiffViewModalSelected", { link = "PmenuSel" })
	-- :dinfo
	set("DiffViewInfoTitle", { link = "Title" })
	set("DiffViewInfoLabel", { link = "Keyword" })
	set("DiffViewInfoHash", { link = "Identifier" })
	set("DiffViewInfoDim", { link = "Comment" })
	set("DiffViewInfoSection", { link = "Title" })
	-- <leader>/ help
	set("DiffViewHelpTitle", { link = "Title" })
	set("DiffViewHelpGroup", { link = "DiffViewInfoSection" })
	set("DiffViewHelpHere", { link = "DiffViewInfoLabel" })
	set("DiffViewHelpKey", { link = "Special" })
	set("DiffViewHelpHint", { link = "Comment" })
	-- winbar panel number
	set("DiffViewPanelNumber", { link = "Title" })
end

-- The groups that colour a pane's lines and numbers (diff, conflict, marks, the other
-- side's cursor): drawn without their colours on the pane's sticky lines
-- (pack-local/sticky-scroll's w:sticky_scroll_plain), which keep the editor's background.
M.line_groups = {
	"DiffViewAdd",
	"DiffViewAddText",
	"DiffViewDelete",
	"DiffViewDeleteText",
	"DiffViewDeleteNr",
	"DiffViewCursorMirror",
	"DiffViewOurs",
	"DiffViewTheirs",
	"DiffViewBase",
	"DiffViewMarker",
	"DiffViewMarked",
	"DiffViewMarkedPartial",
}

local group
function M.setup()
	M.apply()
	group = group or api.nvim_create_augroup("diff_view_hl", { clear = true })
	api.nvim_clear_autocmds({ group = group })
	api.nvim_create_autocmd("ColorScheme", { group = group, callback = M.apply })
end

M._blend = blend

return M

-- Highlight groups. All are `default`, mostly linked to standard groups so any
-- colorscheme (sonokai included) works; heading backgrounds are blended; the
-- characters added to tables have a fixed colour.
local M = {}

local links = {
	MdRenderCode = "ColorColumn",
	MdRenderCodeInfo = "@label",
	MdRenderBullet = "@markup.list",
	MdRenderQuote = "@markup.quote",
	MdRenderDash = "LineNr",
	MdRenderLink = "@markup.link.label",
	MdRenderUnchecked = "@markup.list.unchecked",
	MdRenderChecked = "@markup.list.checked",
	MdRenderTodo = "@markup.raw",
	MdRenderNote = "DiagnosticInfo",
	MdRenderTip = "DiagnosticOk",
	MdRenderImportant = "DiagnosticHint",
	MdRenderWarning = "DiagnosticWarn",
	MdRenderCaution = "DiagnosticError",
}

-- Fixed colours (still `default`, so a colorscheme or nvim_set_hl can override them).
local colors = {
	-- characters md-render adds to tables: delimiter-row dashes and cell padding
	MdRenderTableDelim = { fg = "#cf9d1c" },
	MdRenderTablePad = { fg = "#cf9d1c" },
}

local function color(name, attr)
	local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
	return ok and hl and hl[attr] or nil
end

local function blend(fg, bg, alpha)
	local function ch(c, shift)
		return math.floor(c / 2 ^ shift) % 256
	end
	local out = 0
	for _, shift in ipairs({ 16, 8, 0 }) do
		local v = math.floor(alpha * ch(fg, shift) + (1 - alpha) * ch(bg, shift) + 0.5)
		out = out + v * 2 ^ shift
	end
	return out
end

function M.setup()
	local set = vim.api.nvim_set_hl
	for name, target in pairs(links) do
		set(0, name, { link = target, default = true })
	end
	for name, spec in pairs(colors) do
		set(0, name, vim.tbl_extend("force", spec, { default = true }))
	end
	local bg = color("Normal", "bg") or 0x2d2a2e
	for i = 1, 6 do
		local group = "@markup.heading." .. i
		if not color(group, "fg") then
			group = "Title"
		end
		set(0, "MdRenderH" .. i, { link = group, default = true })
		local fg = color(group, "fg") or 0xe3e1e4
		set(0, "MdRenderH" .. i .. "Bg", { bg = blend(fg, bg, 0.18), default = true })
	end
end

return M

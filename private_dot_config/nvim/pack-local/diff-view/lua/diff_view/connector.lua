-- Connector gutter between two panes (multi view, conflict three-pane view): joins each
-- changed block on the left to its block on the right with a filled band whose edges
-- follow an S-curve (3t² − 2t³), drawn with full / upper-half / lower-half blocks.
-- Only blocks visible in either pane are drawn: O(gutter width × visible rows).
local api = vim.api
local util = require("diff_view.util")

local M = {}

local ns = api.nvim_create_namespace("diff_view_connector")

local HL = {
	add = "DiffViewConnectorAdd",
	delete = "DiffViewConnectorDelete",
	change = "DiffViewConnectorChange",
}

local FULL, UPPER, LOWER = "█", "▀", "▄"

---@class DVConnector
local C = {}
C.__index = C

--- Top of the text area of a window, in screen rows (0-based).
local function text_top(win)
	local info = vim.fn.getwininfo(win)[1]
	if not info then
		return 0
	end
	return info.winrow - 1 + (info.winbar or 0)
end

--- Band ends on one side, in gutter rows (floats). A zero-line side is a thin band
--- (half a row) centred on the boundary.
local function ends(start, count, top, off)
	if count > 0 then
		return start - top + off, start + count - top + off
	end
	local b = start + 1 - top + off
	return b - 0.25, b + 0.25
end

--- Rasterize blocks into rows of cells. Pure; exposed for tests.
--- view = { width, height, ltop, rtop, loff, roff } (tops are 1-based toplines).
--- Returns rows[r] = { [c] = { upper = kind|nil, lower = kind|nil } } for r = 0..height-1.
function M.raster(blocks, view)
	local W, H = view.width, view.height
	local rows = {}
	for r = 0, H - 1 do
		rows[r] = {}
	end
	if W <= 0 or H <= 0 then
		return rows
	end
	-- first block whose lower end (either side) is below the top of the gutter;
	-- both ends grow with the block index, so their max does too.
	local function bottom(b)
		local _, lb = ends(b[1], b[2], view.ltop, view.loff)
		local _, rb = ends(b[3], b[4], view.rtop, view.roff)
		return math.max(lb, rb)
	end
	local lo, hi, first = 1, #blocks, #blocks + 1
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		if bottom(blocks[mid]) > 0 then
			first = mid
			hi = mid - 1
		else
			lo = mid + 1
		end
	end
	for i = first, #blocks do
		local b = blocks[i]
		local lt, lb = ends(b[1], b[2], view.ltop, view.loff)
		local rt, rb = ends(b[3], b[4], view.rtop, view.roff)
		if lt >= H and rt >= H then
			break
		end
		local kind = b.kind or (b[2] == 0 and "add" or (b[4] == 0 and "delete" or "change"))
		for c = 0, W - 1 do
			local t = (c + 0.5) / W
			local s = t * t * (3 - 2 * t)
			local top = lt + (rt - lt) * s
			local bot = lb + (rb - lb) * s
			local r0 = math.max(0, math.floor(top))
			local r1 = math.min(H - 1, math.ceil(bot) - 1)
			for r = r0, r1 do
				local cell = rows[r][c]
				if not cell then
					cell = {}
					rows[r][c] = cell
				end
				local um, lm = r + 0.25, r + 0.75
				if top <= um and um < bot then
					cell.upper = kind
				end
				if top <= lm and lm < bot then
					cell.lower = kind
				end
			end
		end
	end
	return rows
end

--- Text and highlight runs for rasterized rows.
local function render_rows(rows, W, H)
	local lines, marks = {}, {}
	for r = 0, H - 1 do
		local parts, byte = {}, 0
		local run_kind, run_start = nil, 0
		for c = 0, W - 1 do
			local cell = rows[r][c]
			local ch, kind = " ", nil
			if cell then
				if cell.upper and cell.lower then
					ch, kind = FULL, cell.upper
				elseif cell.upper then
					ch, kind = UPPER, cell.upper
				elseif cell.lower then
					ch, kind = LOWER, cell.lower
				end
			end
			if kind ~= run_kind then
				if run_kind then
					marks[#marks + 1] = { r, run_start, byte, HL[run_kind] }
				end
				run_kind, run_start = kind, byte
			end
			parts[#parts + 1] = ch
			byte = byte + #ch
		end
		if run_kind then
			marks[#marks + 1] = { r, run_start, byte, HL[run_kind] }
		end
		lines[r + 1] = table.concat(parts)
	end
	return lines, marks
end
M._render_rows = render_rows

---@param o { gutter_win: integer, left_win: integer, right_win: integer }
---@return DVConnector
function M.new(o)
	local self = setmetatable({
		gutter_win = o.gutter_win,
		left_win = o.left_win,
		right_win = o.right_win,
		blocks = {},
		closed = false,
	}, C)
	self.buf = util.scratch(nil)
	util.set_win_buf(self.gutter_win, self.buf)
	local wo = vim.wo[self.gutter_win]
	wo.number = false
	wo.relativenumber = false
	wo.signcolumn = "no"
	wo.foldcolumn = "0"
	wo.statuscolumn = ""
	wo.wrap = false
	wo.cursorline = false
	wo.cursorcolumn = false
	wo.list = false
	wo.spell = false
	wo.winfixwidth = true
	wo.winfixbuf = true
	wo.fillchars = "eob: "
	wo.scrolloff = 0
	self.group = api.nvim_create_augroup("diff_view_connector_" .. self.buf, { clear = true })
	api.nvim_create_autocmd("WinScrolled", {
		group = self.group,
		callback = function()
			local ev = vim.v.event
			if ev[tostring(self.left_win)] or ev[tostring(self.right_win)] or ev[tostring(self.gutter_win)] then
				self:redraw()
			end
		end,
	})
	api.nvim_create_autocmd("WinResized", {
		group = self.group,
		callback = function()
			self:redraw()
		end,
	})
	return self
end

---@param blocks table[] { {ls, lc, rs, rc, kind = ...} } sorted, unified convention
function C:set_blocks(blocks)
	self.blocks = blocks or {}
end

function C:_valid()
	return not self.closed
		and api.nvim_win_is_valid(self.gutter_win)
		and api.nvim_win_is_valid(self.left_win)
		and api.nvim_win_is_valid(self.right_win)
		and api.nvim_buf_is_valid(self.buf)
end

--- Current geometry (exposed for tests).
function C:view()
	local g0 = text_top(self.gutter_win)
	return {
		width = api.nvim_win_get_width(self.gutter_win),
		height = api.nvim_win_get_height(self.gutter_win),
		ltop = vim.fn.line("w0", self.left_win),
		rtop = vim.fn.line("w0", self.right_win),
		loff = text_top(self.left_win) - g0,
		roff = text_top(self.right_win) - g0,
	}
end

function C:redraw()
	if not self:_valid() then
		return
	end
	local v = self:view()
	local rows = M.raster(self.blocks, v)
	local lines, marks = render_rows(rows, v.width, v.height)
	util.set_lines(self.buf, lines)
	api.nvim_buf_clear_namespace(self.buf, ns, 0, -1)
	for _, m in ipairs(marks) do
		api.nvim_buf_set_extmark(self.buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], strict = false })
	end
	-- keep the gutter itself unscrolled
	if vim.fn.line("w0", self.gutter_win) ~= 1 then
		api.nvim_win_call(self.gutter_win, function()
			vim.fn.winrestview({ topline = 1, lnum = 1, leftcol = 0 })
		end)
	end
end

--- Text of the gutter buffer (tests).
function C:lines()
	return api.nvim_buf_get_lines(self.buf, 0, -1, false)
end

function C:close()
	if self.closed then
		return
	end
	self.closed = true
	pcall(api.nvim_del_augroup_by_id, self.group)
	require("diff_view.diffctl").release(self.gutter_win, self.buf)
end

return M

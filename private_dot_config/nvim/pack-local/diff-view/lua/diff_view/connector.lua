-- Connector gutter between two panes (multi view, conflict three-pane view): joins each
-- changed block on the left to its block on the right with a filled band.
--
-- Two renderers (specs/multi-view.md "Connector drawing"):
--   kitty  anti-aliased Bézier ribbons drawn as an image (ribbon.lua) and shown through
--          Kitty graphics Unicode placeholders (pack_local.kitty through kitty.lua), when the terminal supports it;
--   cells  edges follow an S-curve (3t² − 2t³), drawn with full / upper / lower half blocks.
-- Only blocks visible in either pane are drawn.
local api = vim.api
local util = require("diff_view.util")
local kitty = require("diff_view.kitty")
local has_ribbon, ribbon = pcall(require, "diff_view.ribbon")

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

--- Rows from the top of a pane's text area to the top of line `line` (continuous).
--- `rowf` is the pane's row function when it wraps (M.row_fn); else one row a line.
local function row_of(line, top, rowf)
	if rowf then
		return rowf(line)
	end
	return line - top
end

--- Band ends on one side, in gutter rows (floats). A zero-line side is a thin band
--- (half a row) centred on the boundary.
local function ends(start, count, top, off, rowf)
	if count > 0 then
		return row_of(start, top, rowf) + off, row_of(start + count, top, rowf) + off
	end
	local b = row_of(start + 1, top, rowf) + off
	return b - 0.25, b + 0.25
end

--- Row function of a wrapping pane: line -> rows from the top of its text area to
--- the top of that line, measured with nvim_win_text_height for the lines in view
--- only (lines above the view and past the measured ones count one row each, which
--- keeps it increasing: band order and the visibility search rely on it). nil when
--- the pane does not wrap (then a line is a row).
---@param win integer
---@param top integer topline
---@param height integer rows to measure (the pane's height)
---@return fun(line: integer): number|nil
function M.row_fn(win, top, height)
	if not vim.wo[win].wrap then
		return nil
	end
	local count = api.nvim_buf_line_count(api.nvim_win_get_buf(win))
	-- a topline longer than the window can start scrolled into ('skipcol')
	local skip = 0
	local view = api.nvim_win_call(win, vim.fn.winsaveview)
	if (view.skipcol or 0) > 0 then
		local info = vim.fn.getwininfo(win)[1]
		local w = info and (info.width - info.textoff) or 0
		if w > 0 then
			skip = math.floor(view.skipcol / w)
		end
	end
	local tops = { [top] = -skip }
	local acc, l = -skip, top
	while l <= count and acc <= height + 2 do
		acc = acc + api.nvim_win_text_height(win, { start_row = l - 1, end_row = l - 1 }).all
		l = l + 1
		tops[l] = acc
	end
	local last = l
	return function(x)
		if x <= top then
			return x - top - skip
		elseif x >= last then
			return tops[last] + (x - last)
		end
		return tops[x]
	end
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
		local _, lb = ends(b[1], b[2], view.ltop, view.loff, view.lrow)
		local _, rb = ends(b[3], b[4], view.rtop, view.roff, view.rrow)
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
		local lt, lb = ends(b[1], b[2], view.ltop, view.loff, view.lrow)
		local rt, rb = ends(b[3], b[4], view.rtop, view.roff, view.rrow)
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

--- Ribbons for the image renderer: band ends in gutter rows (fractional), exact
--- boundaries for zero-line sides. Same visibility rules as M.raster. Pure.
function M.ribbons(blocks, view)
	local H = view.height
	local out = {}
	local function side(start, count, top, off, rowf)
		if count > 0 then
			return row_of(start, top, rowf) + off, row_of(start + count, top, rowf) + off
		end
		local b = row_of(start + 1, top, rowf) + off
		return b, b
	end
	local lo, hi, first = 1, #blocks, #blocks + 1
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		local b = blocks[mid]
		local _, lb = side(b[1], b[2], view.ltop, view.loff, view.lrow)
		local _, rb = side(b[3], b[4], view.rtop, view.roff, view.rrow)
		if math.max(lb, rb) > -1 then
			first = mid
			hi = mid - 1
		else
			lo = mid + 1
		end
	end
	for i = first, #blocks do
		local b = blocks[i]
		local lt, lb = side(b[1], b[2], view.ltop, view.loff, view.lrow)
		local rt, rb = side(b[3], b[4], view.rtop, view.roff, view.rrow)
		if lt > H + 1 and rt > H + 1 then
			break
		end
		local kind = b.kind or (b[2] == 0 and "add" or (b[4] == 0 and "delete" or "change"))
		out[#out + 1] = { lt = lt, lb = lb, rt = rt, rb = rb, kind = kind }
	end
	return out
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

---@param o { gutter_win: integer, left_win: integer, right_win: integer, fill?: { left: string, right: string } }
--- `fill` names the highlight groups whose background colours the ribbons (image
--- renderer); default: the multi view's deleted (left) and added (right) line colours.
---@return DVConnector
function M.new(o)
	local self = setmetatable({
		gutter_win = o.gutter_win,
		left_win = o.left_win,
		right_win = o.right_win,
		fill = o.fill,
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
				-- the other pane follows this scroll: let it move first, then draw once
				require("diff_view.scrollsync").settle()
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
	-- image renderer: new colours, a resize, or a terminal that may have dropped images
	-- (a font size change that keeps the rows and columns: pack_local.kitty re-checks it)
	api.nvim_create_autocmd("ColorScheme", {
		group = self.group,
		callback = function()
			self:_define_groups()
			self:redraw(true)
		end,
	})
	api.nvim_create_autocmd("VimResized", {
		group = self.group,
		callback = function()
			if self.img then
				kitty.remeasure()
				self:redraw(true)
			end
		end,
	})
	api.nvim_create_autocmd("FocusGained", {
		group = self.group,
		callback = function()
			if self.img then
				kitty.remeasure()
				self:redraw(true)
			end
		end,
	})
	self.unsubscribe = kitty.on_change("connector" .. self.buf, function()
		self:redraw(true)
	end)
	kitty.resolve()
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

--- Current geometry (exposed for tests). `lrow` / `rrow`: row functions of panes
--- that wrap (M.row_fn), so bands follow wrapped lines; nil for nowrap panes.
function C:view()
	local g0 = text_top(self.gutter_win)
	local height = api.nvim_win_get_height(self.gutter_win)
	local ltop = vim.fn.line("w0", self.left_win)
	local rtop = vim.fn.line("w0", self.right_win)
	return {
		width = api.nvim_win_get_width(self.gutter_win),
		height = height,
		ltop = ltop,
		rtop = rtop,
		loff = text_top(self.left_win) - g0,
		roff = text_top(self.right_win) - g0,
		lrow = M.row_fn(self.left_win, ltop, height),
		rrow = M.row_fn(self.right_win, rtop, height),
	}
end

local function hl_color(name, key)
	local ok, hl = pcall(api.nvim_get_hl, 0, { name = name, link = false })
	return ok and hl and hl[key] or nil
end

local function rgb(c)
	return math.floor(c / 65536) % 256, math.floor(c / 256) % 256, c % 256
end

--- `c` pushed further from `base` (a stronger tint for edge lines).
local function intensify(c, base, k)
	local r, g, b = rgb(c)
	local br, bg, bb = rgb(base)
	local function m(x, y)
		local v = math.floor(y + (x - y) * k + 0.5)
		return math.max(0, math.min(255, v))
	end
	return m(r, br) * 65536 + m(g, bg) * 256 + m(b, bb)
end

--- Ribbon colours: fill = the panes' line colours, edge = a stronger tint.
function C:_palette()
	local base = hl_color("Normal", "bg") or (vim.o.background == "light" and 0xffffff or 0x1a1b26)
	if self.fill then
		local l = hl_color(self.fill.left, "bg") or base
		local r = hl_color(self.fill.right, "bg") or base
		local p = { fill_l = l, fill_r = r, edge_l = intensify(l, base, 2.2), edge_r = intensify(r, base, 2.2) }
		return { add = p, delete = p, change = p }
	end
	local add = hl_color("DiffViewAdd", "bg") or base
	local del = hl_color("DiffViewDelete", "bg") or base
	local adde = hl_color("DiffViewConnectorAdd", "fg") or intensify(add, base, 2.2)
	local dele = hl_color("DiffViewConnectorDelete", "fg") or intensify(del, base, 2.2)
	return {
		add = { fill_l = add, fill_r = add, edge_l = adde, edge_r = adde },
		delete = { fill_l = del, fill_r = del, edge_l = dele, edge_r = dele },
		change = { fill_l = del, fill_r = add, edge_l = dele, edge_r = adde },
	}
end

--- Highlight groups whose foreground names each image id (placeholder cells).
function C:_define_groups()
	if not self.img then
		return
	end
	for i, id in ipairs(self.img.ids) do
		self.img.groups[i] = "DiffViewConnectorImage" .. id
		api.nvim_set_hl(0, self.img.groups[i], { fg = kitty.id_color(id) })
	end
end

function C:_drop_image()
	local img = self.img
	if not img then
		return
	end
	self.img = nil
	kitty.delete(img.ids)
	for _, g in ipairs(img.groups) do
		pcall(api.nvim_set_hl, 0, g, {})
	end
	if api.nvim_buf_is_valid(self.buf) then
		api.nvim_buf_clear_namespace(self.buf, ns, 0, -1)
	end
end

local function key_of(ribbons, palette, w, h, ch)
	local parts = { w, h, ch }
	for _, k in ipairs({ "add", "delete", "change" }) do
		local p = palette[k]
		parts[#parts + 1] = ("%x/%x/%x/%x"):format(p.fill_l, p.fill_r, p.edge_l, p.edge_r)
	end
	for _, r in ipairs(ribbons) do
		parts[#parts + 1] = ("%s%d,%d,%d,%d"):format(
			r.kind:sub(1, 1),
			math.floor(r.lt * ch + 0.5),
			math.floor(r.lb * ch + 0.5),
			math.floor(r.rt * ch + 0.5),
			math.floor(r.rb * ch + 0.5)
		)
	end
	return table.concat(parts, ";")
end

--- Draw with the image renderer. False when it cannot (caller falls back to cells).
function C:_draw_image(v, force)
	local cols, rows = v.width, v.height
	if cols <= 0 or rows <= 0 or cols > kitty.MAX_CELLS or rows > kitty.MAX_CELLS then
		return false
	end
	if not self.img then
		self.img = { ids = { kitty.alloc_id(), kitty.alloc_id() }, groups = {}, cur = 2 }
		self:_define_groups()
	end
	local img = self.img
	if img.cols ~= cols or img.rows ~= rows then
		util.set_lines(self.buf, kitty.placeholder_lines(cols, rows))
		img.cols, img.rows, img.key = cols, rows, nil
	end
	local cell = kitty.cell_size()
	local ribbons = M.ribbons(self.blocks, v)
	local palette = self:_palette()
	local key = key_of(ribbons, palette, cols * cell.w, rows * cell.h, cell.h)
	if force or key ~= img.key then
		local w, h = cols * cell.w, rows * cell.h
		local rgba = ribbon.raster({ w = w, h = h, ch = cell.h, ribbons = ribbons, palette = palette })
		-- two ids, alternating: the cells switch to the new image only once it is sent,
		-- so the old one stays on screen until then (no flicker)
		local nxt = img.cur % 2 + 1
		if not kitty.transmit(img.ids[nxt], rgba, w, h, cols, rows) then
			return false
		end
		img.cur, img.key = nxt, key
		api.nvim_buf_clear_namespace(self.buf, ns, 0, -1)
		api.nvim_buf_set_extmark(self.buf, ns, 0, 0, {
			end_row = rows,
			end_col = 0,
			hl_group = img.groups[nxt],
			strict = false,
		})
	end
	return true
end

function C:redraw(force)
	if not self:_valid() then
		return
	end
	local v = self:view()
	if has_ribbon and kitty.status() == "kitty" and self:_draw_image(v, force) then
		self:_keep_top()
		return
	end
	if self.img then
		self:_drop_image()
	end
	local rows = M.raster(self.blocks, v)
	local lines, marks = render_rows(rows, v.width, v.height)
	util.set_lines(self.buf, lines)
	api.nvim_buf_clear_namespace(self.buf, ns, 0, -1)
	for _, m in ipairs(marks) do
		api.nvim_buf_set_extmark(self.buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], strict = false })
	end
	self:_keep_top()
end

--- Keep the gutter itself unscrolled.
function C:_keep_top()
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
	if self.unsubscribe then
		self.unsubscribe()
	end
	self:_drop_image()
	require("diff_view.diffctl").release(self.gutter_win, self.buf)
end

return M

-- Multi-panel view (JetBrains style): old version on the left (read-only scratch),
-- new version on the right (your real buffer when editable, else read-only scratch),
-- a connector gutter between them, synced scrolling, and the cursor line mirrored on
-- the other side. No filler lines: each side keeps its natural shape.
local api = vim.api
local util = require("diff_view.util")
local diffctl = require("diff_view.diffctl")
local connector = require("diff_view.connector")
local scrollsync = require("diff_view.scrollsync")

local M = {}

local PRIO_LINE = 50
local PRIO_WORD = 160

local function set_mark(buf, ns, row, col, opts)
	opts.strict = false
	return pcall(api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

local function paint_row(buf, ns, row, line_hl, word_hl, words)
	set_mark(buf, ns, row, 0, { line_hl_group = line_hl, priority = PRIO_LINE })
	if words then
		for i = 1, #words - 1, 2 do
			if words[i + 1] > words[i] then
				set_mark(buf, ns, row, words[i], { end_col = words[i + 1], hl_group = word_hl, priority = PRIO_WORD })
			end
		end
	end
end

local function save_wo(win, names)
	local saved = {}
	for _, n in ipairs(names) do
		saved[n] = vim.wo[win][n]
	end
	return saved
end

local function restore_wo(win, saved)
	if not api.nvim_win_is_valid(win) then
		return
	end
	for n, v in pairs(saved) do
		pcall(function()
			vim.wo[win][n] = v
		end)
	end
end

---@class DVMulti
local V = {}
V.__index = V

local WO = { "wrap", "linebreak", "breakindent", "list", "foldenable", "winfixbuf" }

function M.open(o)
	local self = setmetatable({
		left_win = o.left_win,
		gutter_win = o.gutter_win,
		right_win = o.right_win,
		opts = o.opts or require("diff_view.config").options,
		on_diff = o.on_diff,
		closed = false,
		created = {},
		rendered = {},
	}, V)
	self.saved_left = save_wo(self.left_win, WO)
	self.saved_right = save_wo(self.right_win, WO)
	local old_lines = o.old and o.old.lines or {}
	self.old_lines = old_lines
	self.deleted = o.new == nil
	-- left: old side
	local old_label = (o.old and o.old.label) or "(new file)"
	self.left_buf = util.scratch(old_label, o.old and o.old.ft or (o.new and o.new.ft) or nil)
	self.created[#self.created + 1] = self.left_buf
	util.set_lines(self.left_buf, old_lines)
	-- right: new side
	if o.new and o.new.buf then
		self.editable = true
		self.right_buf = o.new.buf
	else
		local lines = o.new and o.new.lines or {}
		local label = (o.new and o.new.label) or "(deleted)"
		self.right_buf = util.scratch(label, o.new and o.new.ft or (o.old and o.old.ft) or nil)
		self.created[#self.created + 1] = self.right_buf
		util.set_lines(self.right_buf, lines)
	end
	vim.wo[self.left_win].winfixbuf = false
	util.set_win_buf(self.left_win, self.left_buf)
	vim.wo[self.left_win].winfixbuf = true
	vim.wo[self.right_win].winfixbuf = false
	util.set_win_buf(self.right_win, self.right_buf)
	if not self.editable then
		vim.wo[self.right_win].winfixbuf = true
	else
		diffctl.gitlens(self.right_buf, true)
	end
	-- soft wrap for prose filetypes (option wrap_filetypes), else nowrap; set before the
	-- first draw: connectors and synced scrolling measure wrapped rows
	local ft = (o.new and o.new.ft) or (o.old and o.old.ft)
	if not ft or ft == "" then
		ft = vim.bo[self.right_buf].filetype
	end
	self.soft_wrap = util.soft_wrap_ft(ft, self.opts)
	for _, w in ipairs({ self.left_win, self.right_win }) do
		if self.soft_wrap then
			util.set_soft_wrap(w)
		else
			util.clear_soft_wrap(w)
			vim.wo[w].wrap = false
		end
		vim.wo[w].foldenable = false
	end
	self.ns_left = diffctl.ns_alloc({ self.left_win })
	self.ns_right = diffctl.ns_alloc({ self.right_win })
	self.ns_mirror = diffctl.ns_alloc({ self.left_win, self.right_win })
	self.conn = connector.new({ gutter_win = self.gutter_win, left_win = self.left_win, right_win = self.right_win })
	self.sync = scrollsync.new({ left_win = self.left_win, right_win = self.right_win, blocks = {} })
	self.group = api.nvim_create_augroup("diff_view_multi_" .. self.ns_left, { clear = true })
	local new_spec
	if self.editable then
		new_spec = { buf = self.right_buf }
	else
		new_spec = { lines = o.new and o.new.lines or {} }
	end
	self.ctl = diffctl.new({
		old_lines = old_lines,
		new = new_spec,
		opts = self.opts,
		on_result = function(res)
			self:_on_result(res)
		end,
	})
	self:_autocmds()
	self:render(true)
	self.sync:sync_from(self.right_win)
	self.conn:redraw()
	return self
end

function V:_autocmds()
	api.nvim_create_autocmd("WinScrolled", {
		group = self.group,
		callback = function()
			local ev = vim.v.event
			if ev[tostring(self.left_win)] or ev[tostring(self.right_win)] then
				self:render(false)
			end
		end,
	})
	api.nvim_create_autocmd("WinResized", {
		group = self.group,
		callback = function()
			self:render(true)
		end,
	})
	api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
		group = self.group,
		callback = function(ev)
			if ev.buf == self.left_buf or ev.buf == self.right_buf then
				self:mirror()
			end
		end,
	})
end

function V:_on_result(res)
	if self.closed then
		return
	end
	self.result = res
	self.blocks = diffctl.blocks(res.hunks)
	local starts_l, starts_r = {}, {}
	local nl = api.nvim_buf_is_valid(self.left_buf) and api.nvim_buf_line_count(self.left_buf) or 1
	local nr = api.nvim_buf_is_valid(self.right_buf) and api.nvim_buf_line_count(self.right_buf) or 1
	for _, h in ipairs(res.hunks or {}) do
		-- a zero-line side starts at the line after the boundary
		local ls = h[2] > 0 and h[1] or math.max(1, math.min(h[1] + 1, nl))
		local rs = h[4] > 0 and h[3] or math.max(1, math.min(h[3] + 1, nr))
		if starts_l[#starts_l] ~= ls then
			starts_l[#starts_l + 1] = ls
		end
		if starts_r[#starts_r] ~= rs then
			starts_r[#starts_r + 1] = rs
		end
	end
	self.starts_l, self.starts_r = starts_l, starts_r
	if self.conn then
		self.conn:set_blocks(self.blocks)
		self.sync:set_blocks(self.blocks)
		self.rendered = {}
		self:render(true)
		self.conn:redraw()
		self:mirror()
	end
	if self.on_diff then
		self.on_diff(res)
	end
end

--- Mark ranges for one side: old (left) or new (right).
function V:_render_side(side, force)
	local win = side == "left" and self.left_win or self.right_win
	local buf = side == "left" and self.left_buf or self.right_buf
	local ns = side == "left" and self.ns_left or self.ns_right
	if not (api.nvim_win_is_valid(win) and api.nvim_buf_is_valid(buf)) or api.nvim_win_get_buf(win) ~= buf then
		return
	end
	local res = self.result
	if not res then
		return
	end
	local top, bot = diffctl.visible(win)
	local h = api.nvim_win_get_height(win)
	local r = self.rendered[side]
	if not force and r and top >= r[1] and bot <= r[2] then
		return
	end
	local a, b = math.max(1, top - h), bot + h
	api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	local hunks = res.hunks or {}
	local si, ci = 1, 2
	local line_hl, word_hl, ranges = "DiffViewDelete", "DiffViewDeleteText", res.old_ranges
	if side == "right" then
		si, ci = 3, 4
		line_hl, word_hl, ranges = "DiffViewAdd", "DiffViewAddText", res.new_ranges
	end
	local nlines = api.nvim_buf_line_count(buf)
	local idx = diffctl.bsearch_ge(hunks, a, function(x)
		return x[si] + math.max(x[ci], 1) - 1
	end)
	for i = idx, #hunks do
		local hk = hunks[i]
		local s, c = hk[si], hk[ci]
		if s > b then
			break
		end
		if c > 0 then
			for l = math.max(s, a), math.min(s + c - 1, b, nlines) do
				paint_row(buf, ns, l - 1, line_hl, word_hl, ranges[l])
			end
		end
	end
	self.rendered[side] = { a, b }
end

function V:render(force)
	if self.closed then
		return
	end
	self:_render_side("left", force)
	self:_render_side("right", force)
end

--- Mirror the cursor line of the focused pane onto the other pane.
function V:mirror()
	if self.closed or not self.result then
		return
	end
	local cur = api.nvim_get_current_win()
	local src, dst, dbuf, sbuf, from_right
	if cur == self.left_win then
		src, dst, sbuf, dbuf, from_right = self.left_win, self.right_win, self.left_buf, self.right_buf, false
	elseif cur == self.right_win then
		src, dst, sbuf, dbuf, from_right = self.right_win, self.left_win, self.right_buf, self.left_buf, true
	else
		return
	end
	if not (api.nvim_buf_is_valid(dbuf) and api.nvim_buf_is_valid(sbuf)) then
		return
	end
	local mirror_ns = self.ns_mirror
	pcall(api.nvim_buf_clear_namespace, sbuf, mirror_ns, 0, -1)
	pcall(api.nvim_buf_clear_namespace, dbuf, mirror_ns, 0, -1)
	local l = api.nvim_win_get_cursor(src)[1]
	local m = scrollsync.map_line(self.blocks or {}, l, from_right, api.nvim_buf_line_count(dbuf))
	self.mirror_line = { win = dst, line = m }
	set_mark(dbuf, mirror_ns, m - 1, 0, { line_hl_group = "DiffViewCursorMirror", priority = 40 })
end

local function cursor_row(win)
	return api.nvim_win_get_cursor(win)[1]
end

function V:_move(dir)
	if self.closed then
		return false
	end
	self.ctl:flush()
	local cur = api.nvim_get_current_win()
	local in_left = cur == self.left_win
	local win = in_left and self.left_win or self.right_win
	if not api.nvim_win_is_valid(win) then
		return false
	end
	local starts = in_left and self.starts_l or self.starts_r
	if not starts or #starts == 0 then
		return false
	end
	local row = cursor_row(win)
	local idx
	if dir > 0 then
		idx = diffctl.bsearch_ge(starts, row + 1, function(x)
			return x
		end)
	else
		idx = diffctl.bsearch_le(starts, row - 1, function(x)
			return x
		end)
	end
	local target = starts[idx]
	if not target then
		return false
	end
	-- the matching block start on the other side
	local other = in_left and self.right_win or self.left_win
	local other_starts = in_left and self.starts_r or self.starts_l
	local ot = other_starts[idx]
	api.nvim_win_set_cursor(win, { target, 0 })
	api.nvim_win_call(win, function()
		vim.cmd("normal! zz")
	end)
	if ot and api.nvim_win_is_valid(other) then
		local n = api.nvim_buf_line_count(api.nvim_win_get_buf(other))
		pcall(api.nvim_win_set_cursor, other, { math.max(1, math.min(ot, n)), 0 })
	end
	self.sync:sync_from(win)
	self:render(false)
	self.conn:redraw()
	self:mirror()
	return true
end

function V:next_change()
	return self:_move(1)
end

function V:prev_change()
	return self:_move(-1)
end

--- Cursor line on the new side (old side when the file was deleted).
function V:cursor_line()
	if self.closed then
		return nil
	end
	local cur = api.nvim_get_current_win()
	if self.deleted then
		return api.nvim_win_is_valid(self.left_win) and cursor_row(self.left_win) or nil
	end
	if cur == self.left_win then
		local l = cursor_row(self.left_win)
		return scrollsync.map_line(self.blocks or {}, l, false, api.nvim_buf_line_count(self.right_buf))
	end
	if api.nvim_win_is_valid(self.right_win) then
		return cursor_row(self.right_win)
	end
	return nil
end

function V:set_cursor_line(lnum)
	if self.closed or not lnum or not api.nvim_win_is_valid(self.right_win) then
		return
	end
	local n = api.nvim_buf_line_count(self.right_buf)
	lnum = math.max(1, math.min(lnum, n))
	api.nvim_win_set_cursor(self.right_win, { lnum, 0 })
	api.nvim_win_call(self.right_win, function()
		vim.cmd("normal! zz")
	end)
	if api.nvim_win_is_valid(self.left_win) then
		local m = scrollsync.map_line(self.blocks or {}, lnum, true, api.nvim_buf_line_count(self.left_buf))
		pcall(api.nvim_win_set_cursor, self.left_win, { m, 0 })
	end
	self.sync:sync_from(self.right_win)
	self:render(false)
	self.conn:redraw()
end

--- Cursor on line `m.lnum` of side `m.side` ("old" | "new") at byte `m.col`, centred
--- (a search match). An old line focuses the left pane when the main area has focus.
---@param m { side: "old"|"new", lnum: integer, col?: integer }
function V:goto_match(m)
	if self.closed then
		return
	end
	local col = m.col or 0
	if m.side == "new" and not self.deleted then
		self:set_cursor_line(m.lnum)
		pcall(api.nvim_win_set_cursor, self.right_win, { cursor_row(self.right_win), col })
		return
	end
	if not api.nvim_win_is_valid(self.left_win) then
		return
	end
	local l = math.max(1, math.min(m.lnum, api.nvim_buf_line_count(self.left_buf)))
	if api.nvim_get_current_win() == self.right_win then
		api.nvim_set_current_win(self.left_win)
	end
	pcall(api.nvim_win_set_cursor, self.left_win, { l, col })
	api.nvim_win_call(self.left_win, function()
		vim.cmd("normal! zz")
	end)
	self.sync:sync_from(self.left_win)
	self:render(false)
	self.conn:redraw()
end

function V:buffers()
	return { self.left_buf, self.right_buf }
end

function V:windows()
	return { self.left_win, self.right_win }
end

function V:close()
	if self.closed then
		return
	end
	self.closed = true
	pcall(api.nvim_del_augroup_by_id, self.group)
	self.ctl:close()
	self.sync:close()
	self.conn:close()
	diffctl.ns_free(self.ns_mirror, { self.left_buf, self.right_buf })
	diffctl.ns_free(self.ns_left, { self.left_buf })
	diffctl.ns_free(self.ns_right, { self.right_buf })
	if self.editable then
		diffctl.gitlens(self.right_buf, false)
	end
	diffctl.release(self.left_win, self.left_buf)
	if not self.editable then
		diffctl.release(self.right_win, self.right_buf)
	end
	restore_wo(self.left_win, self.saved_left)
	restore_wo(self.right_win, self.saved_right)
	util.clear_soft_wrap(self.left_win)
	util.clear_soft_wrap(self.right_win)
	self.result, self.blocks = nil, nil
end

return M

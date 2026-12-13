-- Single view (VSCode style), two modes:
--
-- * Editable (new side is your real file buffer): the buffer itself is shown; added
--   and changed lines get line backgrounds, deleted lines are virtual lines above the
--   new lines (old text with old-side syntax colours and old line numbers). `k`/`j` at
--   the edge of a deleted block enter a read-only overlay float that covers exactly
--   those virtual rows, so the cursor can move, select and yank inside deleted text.
-- * Read-only (historical new side, deleted files): one composite scratch buffer with
--   the real old and new lines in unified order; a window-local 'statuscolumn' shows
--   old numbers on deleted rows and new numbers elsewhere. Both sides are syntax
--   coloured from their own complete text (string parsers), not from the composite.
--
-- Extmarks exist only for the visible lines plus one screen above and below and are
-- refreshed on WinScrolled; one namespace per pane, scoped to the pane window.
local api = vim.api
local util = require("diff_view.util")
local diffctl = require("diff_view.diffctl")
local oldhl = require("diff_view.oldhl")

local M = {}

local MAX_VIRT = 5000 -- virtual lines per block; the rest is summarised in one line
local NOOP_KEYS = { "i", "a", "o", "I", "A", "O", "c", "C", "s", "S", "x", "X", "d", "D", "p", "P", "r", "R", "J", "u", "<C-r>", "gi", "gI", "<Del>", "." }

local by_win = {} ---@type table<integer, table> pane window -> composite view (statuscolumn)
local overlays = {} ---@type table<integer, table> overlay float window -> info (statuscolumn)

local PRIO_LINE = 50
local PRIO_SYN = 110
local PRIO_WORD = 160

----------------------------------------------------------------------------------------
-- Text helpers
----------------------------------------------------------------------------------------

local function sorted_ranges(flat)
	if not flat or #flat == 0 then
		return nil
	end
	local out = {}
	for i = 1, #flat - 1, 2 do
		out[#out + 1] = { flat[i], flat[i + 1] }
	end
	table.sort(out, function(a, b)
		return a[1] < b[1]
	end)
	return out
end

--- Split a line into segments { s, e, syn_group|nil, word } covering [0, #line).
local function segments(line, syn, words)
	local n = #line
	local pts = { [0] = true, [n] = true }
	for _, r in ipairs(syn or {}) do
		pts[math.min(r[1], n)] = true
		pts[math.min(r[2], n)] = true
	end
	local wr = sorted_ranges(words)
	for _, r in ipairs(wr or {}) do
		pts[math.max(0, math.min(r[1], n))] = true
		pts[math.max(0, math.min(r[2], n))] = true
	end
	local list = {}
	for p in pairs(pts) do
		list[#list + 1] = p
	end
	table.sort(list)
	local segs = {}
	local si, wi = 1, 1
	syn = syn or {}
	wr = wr or {}
	for i = 1, #list - 1 do
		local s, e = list[i], list[i + 1]
		if s < e then
			while syn[si] and syn[si][2] <= s do
				si = si + 1
			end
			local g = (syn[si] and syn[si][1] <= s) and syn[si][3] or nil
			while wr[wi] and wr[wi][2] <= s do
				wi = wi + 1
			end
			local w = (wr[wi] and wr[wi][1] <= s) and true or false
			segs[#segs + 1] = { s, e, g, w }
		end
	end
	return segs
end
M._segments = segments

local function char_iter(s)
	return s:gmatch("[%z\1-\127\194-\244][\128-\191]*")
end

--- Display chunks for display columns [c0, c0 + width) of a line made of `segs`.
--- `hl(seg)` gives the chunk highlight. Returns chunks, used width, total width.
local function slice(line, segs, tabstop, c0, width, hl)
	local chunks, col, used = {}, 0, 0
	local stop = c0 + width
	local simple = not line:find("[\t%z\1-\31\127-\255]")
	for _, seg in ipairs(segs) do
		local group = hl(seg)
		local part = {}
		if simple then
			local s, e = seg[1], seg[2]
			local a, b = math.max(s, c0), math.min(e, stop)
			if a < b then
				part[1] = line:sub(a + 1, b)
				used = used + (b - a)
			end
			col = e
		else
			for ch in char_iter(line:sub(seg[1] + 1, seg[2])) do
				local disp, w
				if ch == "\t" then
					w = tabstop - (col % tabstop)
					disp = string.rep(" ", w)
				elseif #ch == 1 and (ch:byte() < 32 or ch:byte() == 127) then
					disp = "^" .. string.char((ch:byte() + 64) % 128)
					w = 2
				else
					disp = ch
					w = vim.fn.strdisplaywidth(ch)
				end
				if col >= stop then
					break
				end
				if col + w > c0 then
					if col < c0 or col + w > stop then
						local vis = math.min(col + w, stop) - math.max(col, c0)
						part[#part + 1] = string.rep(" ", vis)
						used = used + vis
					else
						part[#part + 1] = disp
						used = used + w
					end
				end
				col = col + w
			end
		end
		if #part > 0 then
			chunks[#chunks + 1] = { table.concat(part), group }
		end
		if col >= stop then
			break
		end
	end
	return chunks, used
end

local function display_width(line, tabstop)
	if not line:find("[\t%z\1-\31\127-\255]") then
		return #line
	end
	local col = 0
	for ch in char_iter(line) do
		if ch == "\t" then
			col = col + tabstop - (col % tabstop)
		elseif #ch == 1 and (ch:byte() < 32 or ch:byte() == 127) then
			col = col + 2
		else
			col = col + vim.fn.strdisplaywidth(ch)
		end
	end
	return col
end

--- Virtual rows for one deleted line: list of chunk lists (one per screen row).
--- geo = { textoff, width (text area), wrap, leftcol, tabstop, total (window width) }
local function deleted_rows(line, lnum, syn, words, geo)
	local segs = segments(line, syn, words)
	local function hl(seg)
		local g = { "DiffViewDelete" }
		if seg[3] then
			g = { seg[3], "DiffViewDelete" }
		end
		if seg[4] then
			g[#g + 1] = "DiffViewDeleteText"
		end
		return g
	end
	local prefix, blank = nil, nil
	if geo.textoff > 0 then
		local w = geo.textoff - 1
		local num = tostring(lnum)
		if #num > w then
			num = ""
		end
		prefix = { string.rep(" ", w - #num) .. num .. " ", "DiffViewDeleteNr" }
		blank = { string.rep(" ", geo.textoff), "DiffViewDeleteNr" }
	end
	local rows = {}
	local width = math.max(1, geo.width)
	local function row(c0, first)
		local chunks, used = slice(line, segs, geo.tabstop, c0, width, hl)
		local out = {}
		if prefix then
			out[1] = first and prefix or blank
		end
		vim.list_extend(out, chunks)
		if used < width then
			out[#out + 1] = { string.rep(" ", width - used), "DiffViewDelete" }
		end
		return out
	end
	if geo.wrap then
		local total = display_width(line, geo.tabstop)
		local n = math.max(1, math.ceil(total / width))
		for k = 0, n - 1 do
			rows[#rows + 1] = row(k * width, k == 0)
		end
	else
		rows[1] = row(geo.leftcol, true)
	end
	return rows
end
M._deleted_rows = deleted_rows

local function geometry(win, buf)
	local info = vim.fn.getwininfo(win)[1] or { textoff = 0, width = api.nvim_win_get_width(win) }
	local view = api.nvim_win_call(win, vim.fn.winsaveview)
	local total = api.nvim_win_get_width(win)
	return {
		textoff = info.textoff or 0,
		total = total,
		width = math.max(1, total - (info.textoff or 0)),
		wrap = vim.wo[win].wrap,
		leftcol = view.leftcol or 0,
		tabstop = math.max(1, vim.bo[buf].tabstop),
	}
end

local function set_mark(buf, ns, row, col, opts)
	opts.strict = false
	return pcall(api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

--- Line background + word ranges (+ syntax runs) for one buffer row.
local function paint_row(buf, ns, row, line_hl, word_hl, words, syn)
	set_mark(buf, ns, row, 0, { line_hl_group = line_hl, priority = PRIO_LINE })
	if syn then
		for _, r in ipairs(syn) do
			set_mark(buf, ns, row, r[1], { end_col = r[2], hl_group = r[3], priority = PRIO_SYN })
		end
	end
	if words then
		for i = 1, #words - 1, 2 do
			if words[i + 1] > words[i] then
				set_mark(buf, ns, row, words[i], { end_col = words[i + 1], hl_group = word_hl, priority = PRIO_WORD })
			end
		end
	end
end

----------------------------------------------------------------------------------------
-- View object
----------------------------------------------------------------------------------------

---@class DVSingle
local V = {}
V.__index = V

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

--- Open a single view in `o.win`. See the diff-view build contract for `o`.
function M.open(o)
	local self = setmetatable({
		win = o.win,
		opts = o.opts or require("diff_view.config").options,
		on_diff = o.on_diff,
		closed = false,
		created = {},
		rendered = nil,
	}, V)
	self.old_lines = o.old and o.old.lines or {}
	self.old_ft = o.old and o.old.ft or nil
	self.has_old = o.old ~= nil and o.old.lines ~= nil
	self.ns = diffctl.ns_alloc({ self.win })
	self.group = api.nvim_create_augroup("diff_view_single_" .. self.ns .. "_" .. self.win, { clear = true })
	self.saved_wo = save_wo(self.win, { "statuscolumn", "foldenable", "winfixbuf" })
	-- before the buffer goes in: showing it can wrap the window already (markdown's
	-- ftplugin applies pencil's soft mode on BufWinEnter)
	local pre_soft = save_wo(self.win, util.SOFT_WRAP_WO)
	vim.wo[self.win].foldenable = false
	if o.new and o.new.buf then
		self.mode = "edit"
		self.buf = o.new.buf
		self.oldhl = oldhl.new(self.old_lines, self.old_ft)
		vim.wo[self.win].winfixbuf = false
		util.set_win_buf(self.win, self.buf)
		diffctl.gitlens(self.buf, true)
		self.ctl = diffctl.new({
			old_lines = self.old_lines,
			new = { buf = self.buf },
			opts = self.opts,
			on_result = function(res)
				self:_on_result(res)
			end,
		})
	else
		self.mode = "composite"
		self.new_lines = o.new and o.new.lines or nil
		self.new_ft = o.new and o.new.ft or self.old_ft
		local label = (o.new and o.new.label) or (o.old and o.old.label) or "diff"
		self.buf = util.scratch(label, nil)
		self.created[#self.created + 1] = self.buf
		local src = vim.bo[self.buf]
		src.tabstop = vim.bo.tabstop
		util.set_win_buf(self.win, self.buf)
		vim.wo[self.win].winfixbuf = true
		self.oldhl = oldhl.new(self.old_lines, self.old_ft)
		self.newhl = oldhl.new(self.new_lines or {}, self.new_ft)
		if self.new_lines then
			self.ctl = diffctl.new({
				old_lines = self.old_lines,
				new = { lines = self.new_lines },
				opts = self.opts,
				on_result = function(res)
					self:_on_result(res)
				end,
			})
		else
			-- deleted file: everything is a deletion
			self:_on_result({
				hunks = #self.old_lines > 0 and { { 1, #self.old_lines, 0, 0 } } or {},
				pairs = {},
				old_ranges = {},
				new_ranges = {},
				added = 0,
				removed = #self.old_lines,
			})
		end
		by_win[self.win] = self
		vim.wo[self.win].statuscolumn = "%!v:lua.require'diff_view.single'.stc()"
	end
	-- soft wrap for prose filetypes (option wrap_filetypes), before the first draw:
	-- deleted lines are split into rows by the window's wrap. Other files keep the
	-- window's own wrap. Saved and restored only when set here.
	local ft = self.mode == "edit" and vim.bo[self.buf].filetype or (self.new_ft or self.old_ft)
	if util.soft_wrap_ft(ft, self.opts) then
		self.saved_soft = pre_soft
		util.set_soft_wrap(self.win)
	else
		util.clear_soft_wrap(self.win)
	end
	self:_autocmds()
	self:render(true)
	if self.mode == "edit" then
		self:_reveal_top()
	end
	return self
end

function V:_autocmds()
	local win = self.win
	api.nvim_create_autocmd("WinScrolled", {
		group = self.group,
		callback = function()
			local ev = vim.v.event[tostring(win)]
			if not ev then
				return
			end
			if self.overlay and not self:_overlay_view_same() then
				self:_overlay_close()
			end
			self:render(ev.leftcol ~= 0 and self.mode == "edit" and not vim.wo[win].wrap)
		end,
	})
	api.nvim_create_autocmd("WinResized", {
		group = self.group,
		callback = function()
			for _, w in ipairs(vim.v.event.windows or {}) do
				if w == win then
					if self.overlay then
						self:_overlay_close()
					end
					return self:render(true)
				end
			end
		end,
	})
	if self.mode == "edit" then
		api.nvim_create_autocmd("BufLeave", {
			group = self.group,
			buffer = self.buf,
			callback = function()
				if self.overlay and not self.overlay.entering then
					self:_overlay_close()
				end
			end,
		})
	end
end

--- Make virtual lines above line 1 visible right after opening.
function V:_reveal_top()
	local b = self.between and self.between[0]
	if b and api.nvim_win_is_valid(self.win) and vim.fn.line("w0", self.win) == 1 then
		local rows = self:_block_rows(b)
		api.nvim_win_call(self.win, function()
			vim.fn.winrestview({ topline = 1, topfill = math.min(rows, api.nvim_win_get_height(self.win) - 1) })
		end)
	end
end

function V:_on_result(res)
	if self.closed then
		return
	end
	self.result = res
	if self.mode == "edit" then
		self:_index_edit(res)
	else
		self:_compose(res)
	end
	self.rendered = nil
	if self.buf and api.nvim_buf_is_valid(self.buf) and api.nvim_win_is_valid(self.win) then
		self:render(true)
	end
	if self.on_diff then
		self.on_diff(res)
	end
end

----------------------------------------------------------------------------------------
-- Editable mode: indexes
----------------------------------------------------------------------------------------

function V:_index_edit(res)
	local hunks = res.hunks or {}
	-- anchors: rows (new side) that carry marks, sorted by first row
	local anchors, between, starts = {}, {}, {}
	local nlines = api.nvim_buf_is_valid(self.buf) and api.nvim_buf_line_count(self.buf) or 0
	for i, h in ipairs(hunks) do
		local os, oc, ns, nc = h[1], h[2], h[3], h[4]
		local first = nc > 0 and ns or math.max(ns, 1)
		local last = nc > 0 and ns + nc - 1 or first
		anchors[#anchors + 1] = { first = first, last = last, hunk = i }
		if oc > 0 then
			local a = nc > 0 and ns - 1 or ns
			local b = between[a]
			if b then
				b.last = os + oc - 1
				b.hunks[#b.hunks + 1] = i
			else
				between[a] = { first = os, last = os + oc - 1, a = a, hunks = { i } }
			end
		end
		local s = nc > 0 and ns or math.min(ns + 1, math.max(nlines, 1))
		if s < 1 then
			s = 1
		end
		if starts[#starts] ~= s then
			starts[#starts + 1] = s
		end
	end
	table.sort(starts)
	self.anchors, self.between, self.starts = anchors, between, starts
end

----------------------------------------------------------------------------------------
-- Composite mode: unified rows
----------------------------------------------------------------------------------------

--- Unified rows from old/new lines and hunks. Pure; exposed for tests.
--- Returns { lines, side (0 ctx, 1 del, 2 add), old (line per row|nil), new (line per row|nil), starts, near }
function M.compose(old_lines, new_lines, hunks)
	local lines, side, oldn, newn, near, starts = {}, {}, {}, {}, {}, {}
	local n, o = 1, 1
	local function push(text, s, ol, nl, nr)
		local r = #lines + 1
		lines[r] = text
		side[r] = s
		oldn[r] = ol
		newn[r] = nl
		near[r] = nr
	end
	local function ctx_until(stop)
		while n < stop and n <= #new_lines do
			push(new_lines[n], 0, o, n, n)
			n = n + 1
			o = o + 1
		end
	end
	for _, h in ipairs(hunks) do
		local os, oc, ns, nc = h[1], h[2], h[3], h[4]
		local new_first = nc > 0 and ns or ns + 1
		ctx_until(new_first)
		starts[#starts + 1] = #lines + 1
		local anchor = math.max(1, math.min(new_first, #new_lines))
		for k = 0, oc - 1 do
			push(old_lines[os + k] or "", 1, os + k, nil, #new_lines > 0 and anchor or nil)
		end
		for k = 0, nc - 1 do
			push(new_lines[ns + k] or "", 2, nil, ns + k, ns + k)
		end
		o = (oc > 0 and os or os + 1) + oc
		n = new_first + nc
	end
	ctx_until(#new_lines + 1)
	return { lines = lines, side = side, old = oldn, new = newn, near = near, starts = starts }
end

function V:_compose(res)
	local c = M.compose(self.old_lines, self.new_lines or {}, res.hunks or {})
	self.comp = c
	local new_row = {}
	for r = 1, #c.lines do
		if c.new[r] then
			new_row[c.new[r]] = r
		end
	end
	local old_row = {}
	for r = 1, #c.lines do
		if c.old[r] and c.side[r] == 1 then
			old_row[c.old[r]] = r
		end
	end
	self.new_row, self.old_row = new_row, old_row
	local maxn = math.max(#self.old_lines, self.new_lines and #self.new_lines or 0, 1)
	self.numw = #tostring(maxn)
	if api.nvim_buf_is_valid(self.buf) then
		util.set_lines(self.buf, c.lines)
	end
end

--- 'statuscolumn' of composite panes: old number on deleted rows, new number elsewhere.
function M.stc()
	local win = vim.g.statusline_winid
	local v = by_win[win]
	if not v or not v.comp then
		return ""
	end
	local w = v.numw or 1
	if vim.v.virtnum ~= 0 then
		return string.rep(" ", w + 1)
	end
	local r = vim.v.lnum
	local c = v.comp
	local side = c.side[r]
	if side == 1 then
		return "%#DiffViewDeleteNr#" .. ("%" .. w .. "d "):format(c.old[r] or 0) .. "%*"
	end
	local n = c.new[r]
	if not n then
		return string.rep(" ", w + 1)
	end
	local grp = vim.v.relnum == 0 and "CursorLineNr" or "LineNr"
	return "%#" .. grp .. "#" .. ("%" .. w .. "d "):format(n) .. "%*"
end

--- 'statuscolumn' of overlay floats: old numbers.
function M.ostc()
	local info = overlays[vim.g.statusline_winid]
	if not info then
		return ""
	end
	local w = info.textoff - 1
	if vim.v.virtnum ~= 0 or w < 1 then
		return "%#DiffViewDeleteNr#" .. string.rep(" ", info.textoff) .. "%*"
	end
	local num = tostring(info.first + vim.v.lnum - 1)
	if #num > w then
		num = ""
	end
	return "%#DiffViewDeleteNr#" .. string.rep(" ", w - #num) .. num .. " %*"
end

----------------------------------------------------------------------------------------
-- Rendering
----------------------------------------------------------------------------------------

--- Rows whose marks are needed: visible ± one screen.
function V:_range()
	local top, bot = diffctl.visible(self.win)
	local h = api.nvim_win_get_height(self.win)
	return math.max(1, top - h), bot + h, top, bot
end

---@param force? boolean
function V:render(force)
	if self.closed or not api.nvim_win_is_valid(self.win) or not api.nvim_buf_is_valid(self.buf) then
		return
	end
	if api.nvim_win_get_buf(self.win) ~= self.buf or not self.result then
		return
	end
	local a, b, top, bot = self:_range()
	local r = self.rendered
	if not force and r and top >= r[1] and bot <= r[2] then
		return
	end
	api.nvim_buf_clear_namespace(self.buf, self.ns, 0, -1)
	if self.mode == "edit" then
		self:_render_edit(a, b)
	else
		self:_render_composite(a, b)
	end
	self.rendered = { a, b }
end

function V:_render_edit(a, b)
	local res, buf, ns = self.result, self.buf, self.ns
	local nlines = api.nvim_buf_line_count(buf)
	local anchors = self.anchors or {}
	local idx = diffctl.bsearch_ge(anchors, a, function(x)
		return x.last
	end)
	local geo = geometry(self.win, buf)
	self.geo = geo
	local virt_done = {}
	for i = idx, #anchors do
		local an = anchors[i]
		if an.first > b then
			break
		end
		local h = res.hunks[an.hunk]
		local os, oc, ns_, nc = h[1], h[2], h[3], h[4]
		if nc > 0 then
			for l = math.max(ns_, a), math.min(ns_ + nc - 1, b, nlines) do
				paint_row(buf, ns, l - 1, "DiffViewAdd", "DiffViewAddText", res.new_ranges[l], nil)
			end
		end
		if oc > 0 then
			local key = nc > 0 and ns_ - 1 or ns_
			local blk = self.between[key]
			if blk and not virt_done[key] then
				virt_done[key] = true
				self:_place_virt(blk, nlines, geo)
			end
		end
	end
end

--- Virtual rows for a whole block (old lines blk.first..blk.last).
function V:_virt_rows(blk, geo)
	local rows = {}
	local res = self.result
	local last = math.min(blk.last, blk.first + MAX_VIRT - 1)
	self.oldhl:prepare(blk.first, last)
	for l = blk.first, last do
		local line = self.old_lines[l] or ""
		local lrows = deleted_rows(line, l, self.oldhl:line(l), res.old_ranges[l], geo)
		vim.list_extend(rows, lrows)
	end
	if blk.last > last then
		local more = ("… %d more deleted lines"):format(blk.last - last)
		rows[#rows + 1] = { { string.rep(" ", geo.textoff) .. more, "DiffViewDelete" } }
	end
	return rows
end

function V:_block_rows(blk)
	local geo = self.geo or geometry(self.win, self.buf)
	return #self:_virt_rows(blk, geo)
end

function V:_place_virt(blk, nlines, geo)
	local rows = self:_virt_rows(blk, geo)
	local a = blk.a
	local row, above
	if a == 0 then
		row, above = 0, true
	elseif a + 1 <= nlines then
		row, above = a, true -- above line a + 1
	else
		row, above = math.max(0, math.min(a, nlines) - 1), false -- below the last line
	end
	set_mark(self.buf, self.ns, row, 0, {
		virt_lines = rows,
		virt_lines_above = above,
		virt_lines_leftcol = true,
	})
end

function V:_render_composite(a, b)
	local c, buf, ns, res = self.comp, self.buf, self.ns, self.result
	if not c then
		return
	end
	b = math.min(b, #c.lines)
	if a > b then
		return
	end
	-- syntax for the old and new lines in range
	local of, ol, nf, nl
	for r = a, b do
		if c.side[r] == 1 then
			of = of or c.old[r]
			ol = c.old[r]
		elseif c.new[r] then
			nf = nf or c.new[r]
			nl = c.new[r]
		end
	end
	if of then
		self.oldhl:prepare(of, ol)
	end
	if nf then
		self.newhl:prepare(nf, nl)
	end
	for r = a, b do
		local s = c.side[r]
		if s == 1 then
			paint_row(buf, ns, r - 1, "DiffViewDelete", "DiffViewDeleteText", res.old_ranges[c.old[r]], self.oldhl:line(c.old[r]))
		elseif s == 2 then
			paint_row(buf, ns, r - 1, "DiffViewAdd", "DiffViewAddText", res.new_ranges[c.new[r]], self.newhl:line(c.new[r]))
		elseif c.new[r] then
			for _, run in ipairs(self.newhl:line(c.new[r])) do
				set_mark(buf, ns, r - 1, run[1], { end_col = run[2], hl_group = run[3], priority = PRIO_SYN })
			end
		end
	end
end

----------------------------------------------------------------------------------------
-- Navigation
----------------------------------------------------------------------------------------

local function cursor_row(win)
	return api.nvim_win_get_cursor(win)[1]
end

function V:_goto_row(row)
	local win = self.win
	local top, bot = diffctl.visible(win)
	api.nvim_win_set_cursor(win, { row, 0 })
	if row < top or row > bot then
		api.nvim_win_call(win, function()
			vim.cmd("normal! zz")
		end)
	end
	if self.mode == "edit" and row == 1 then
		self:_reveal_top()
	end
end

function V:_move(dir)
	if self.closed or not api.nvim_win_is_valid(self.win) then
		return false
	end
	if self.ctl then
		self.ctl:flush()
	end
	local starts = self.mode == "edit" and self.starts or (self.comp and self.comp.starts)
	if not starts or #starts == 0 then
		return false
	end
	local cur = cursor_row(self.win)
	local target
	if dir > 0 then
		local i = diffctl.bsearch_ge(starts, cur + 1, function(x)
			return x
		end)
		target = starts[i]
	else
		local i = diffctl.bsearch_le(starts, cur - 1, function(x)
			return x
		end)
		target = starts[i]
	end
	if not target then
		return false
	end
	self:_goto_row(target)
	return true
end

function V:next_change()
	return self:_move(1)
end

function V:prev_change()
	return self:_move(-1)
end

--- Cursor line on the new side (old side for deleted files).
function V:cursor_line()
	if self.closed or not api.nvim_win_is_valid(self.win) then
		return nil
	end
	if self.overlay then
		return self.overlay.below or self.overlay.a
	end
	local r = cursor_row(self.win)
	if self.mode == "edit" then
		return r
	end
	local c = self.comp
	if not c then
		return r
	end
	if not self.new_lines then
		return c.old[r]
	end
	return c.near[r] or c.new[r] or 1
end

function V:set_cursor_line(lnum)
	if self.closed or not api.nvim_win_is_valid(self.win) or not lnum then
		return
	end
	local row
	if self.mode == "edit" then
		row = math.max(1, math.min(lnum, api.nvim_buf_line_count(self.buf)))
	elseif not self.new_lines then
		row = self.old_row and self.old_row[lnum] or lnum
	else
		local nl = self.new_lines and #self.new_lines or 0
		lnum = math.max(1, math.min(lnum, nl))
		row = self.new_row and self.new_row[lnum] or 1
	end
	row = math.max(1, math.min(row, api.nvim_buf_line_count(self.buf)))
	api.nvim_win_set_cursor(self.win, { row, 0 })
	api.nvim_win_call(self.win, function()
		vim.cmd("normal! zz")
	end)
end

--- Cursor on line `m.lnum` of side `m.side` ("old" | "new") at byte `m.col`, centred
--- (a search match). A deleted line of an editable file is shown in the deleted-lines
--- overlay, which this opens when the pane is the current window.
---@param m { side: "old"|"new", lnum: integer, col?: integer }
function V:goto_match(m)
	if self.closed or not api.nvim_win_is_valid(self.win) then
		return
	end
	local col = m.col or 0
	local function center(win)
		api.nvim_win_call(win, function()
			vim.cmd("normal! zz")
		end)
	end
	if self.mode == "edit" then
		if m.side == "new" then
			local row = math.max(1, math.min(m.lnum, api.nvim_buf_line_count(self.buf)))
			api.nvim_win_set_cursor(self.win, { row, col })
			center(self.win)
			return
		end
		for _, blk in pairs(self.between or {}) do
			if m.lnum >= blk.first and m.lnum <= blk.last then
				local nlines = api.nvim_buf_line_count(self.buf)
				local row = math.max(1, math.min(blk.a > 0 and blk.a or 1, nlines))
				api.nvim_win_set_cursor(self.win, { row, 0 })
				center(self.win)
				if api.nvim_get_current_win() == self.win then
					self:_overlay_open(blk, false)
					local ov = self.overlay
					if ov and ov.win and api.nvim_win_is_valid(ov.win) then
						pcall(api.nvim_win_set_cursor, ov.win, { m.lnum - blk.first + 1, col })
					end
				end
				return
			end
		end
		return
	end
	local row
	if m.side == "old" then
		row = self.old_row and self.old_row[m.lnum]
	else
		row = self.new_row and self.new_row[m.lnum]
	end
	if not row then
		return self:set_cursor_line(m.lnum)
	end
	api.nvim_win_set_cursor(self.win, { row, col })
	center(self.win)
end

----------------------------------------------------------------------------------------
-- Overlay over deleted virtual lines (editable mode)
----------------------------------------------------------------------------------------

local function text_top(win)
	local info = vim.fn.getwininfo(win)[1]
	return info.winrow - 1 + (info.winbar or 0)
end

local function text_rows(win, lnum)
	local ok, h = pcall(api.nvim_win_text_height, win, { start_row = lnum - 1, end_row = lnum - 1, start_vcol = 0 })
	if ok and h then
		return math.max(1, h.all - (h.fill or 0))
	end
	return 1
end

--- Filler (virtual) rows above buffer line `lnum`.
local function fill_rows(win, lnum)
	local ok, h = pcall(api.nvim_win_text_height, win, { start_row = lnum - 1, end_row = lnum - 1 })
	return ok and h and h.fill or 0
end

--- Scroll `win` down by `n` screen rows, as CTRL-E would: filler rows one at a
--- time, text lines whole. Stops at the last line.
local function scroll_rows_down(win, n)
	api.nvim_win_call(win, function()
		local v = vim.fn.winsaveview()
		local t, f = v.topline, v.topfill or 0
		local last = api.nvim_buf_line_count(0)
		while n > 0 do
			if f > 0 then
				local d = math.min(f, n)
				f, n = f - d, n - d
			elseif t < last then
				n = n - text_rows(win, t)
				t = t + 1
				f = fill_rows(win, t)
			else
				break
			end
		end
		vim.fn.winrestview({ topline = t, topfill = f })
	end)
end

function V:_overlay_view_same()
	local ov = self.overlay
	if not ov or not api.nvim_win_is_valid(self.win) then
		return false
	end
	local v = api.nvim_win_call(self.win, vim.fn.winsaveview)
	return v.topline == ov.view.topline and (v.topfill or 0) == (ov.view.topfill or 0) and v.leftcol == ov.view.leftcol
end

function V:in_overlay()
	return self.overlay ~= nil
end

--- Enter the overlay when a deleted block sits directly above (dir < 0) or below
--- (dir > 0) the cursor line. Returns true when it handled the key.
function V:_overlay_try(dir, count)
	if self.mode ~= "edit" or self.closed or self.overlay then
		return false
	end
	if (count or 1) > 1 then
		return false
	end
	if not api.nvim_win_is_valid(self.win) or api.nvim_get_current_win() ~= self.win then
		return false
	end
	if api.nvim_win_get_buf(self.win) ~= self.buf then
		return false
	end
	if self.ctl then
		self.ctl:flush()
	end
	local l = cursor_row(self.win)
	local a = dir < 0 and l - 1 or l
	local blk = self.between and self.between[a]
	if not blk then
		return false
	end
	self:_overlay_open(blk, dir < 0)
	return true
end

function V:key_up(count)
	return self:_overlay_try(-1, count)
end

function V:key_down(count)
	return self:_overlay_try(1, count)
end

function V:_overlay_open(blk, at_end)
	local win, buf = self.win, self.buf
	local nlines = api.nvim_buf_line_count(buf)
	local a = blk.a
	local below = (a + 1 <= nlines) and a + 1 or nil
	local geo = geometry(win, buf)
	self.geo = geo
	local rows = #self:_virt_rows(blk, geo)
	local height = api.nvim_win_get_height(win)
	local vis_rows = math.min(rows, math.max(1, height - 1))
	-- 1. make the block fully visible
	local function visible_ok()
		local top = text_top(win)
		if a == 0 then
			local v = api.nvim_win_call(win, vim.fn.winsaveview)
			return v.topline == 1 and (v.topfill or 0) >= vis_rows
		end
		local ra = vim.fn.screenpos(win, a, 1).row
		if ra == 0 then
			return false
		end
		local start = ra - 1 - top + text_rows(win, a)
		return start >= 0 and start + vis_rows <= height
	end
	-- Scroll as little as moving onto real lines would: entering downwards, the
	-- block's last row ends at the bottom of the window; entering upwards, its first
	-- row starts at the top.
	if not visible_ok() then
		local ra = (a > 0 and not at_end) and vim.fn.screenpos(win, a, 1).row or 0
		if ra > 0 then
			local start = ra - 1 - text_top(win) + text_rows(win, a)
			scroll_rows_down(win, start + vis_rows - height)
		end
		if not visible_ok() then
			api.nvim_win_call(win, function()
				if a == 0 then
					vim.fn.winrestview({ topline = 1, topfill = vis_rows })
				elseif at_end then
					vim.fn.winrestview({ topline = below or a, topfill = vis_rows })
				else
					vim.fn.winrestview({ topline = a, topfill = 0 })
				end
			end)
		end
		self:render(true)
	end
	-- 2. float row (relative to the text area)
	local top = text_top(win)
	local row
	if a == 0 then
		row = vim.fn.screenpos(win, 1, 1).row - 1 - top - vis_rows
	else
		row = vim.fn.screenpos(win, a, 1).row - 1 - top + text_rows(win, a)
	end
	row = math.max(0, row)
	-- 3. buffer with the deleted lines
	local fbuf = util.scratch(nil)
	local lines = {}
	for l = blk.first, blk.last do
		lines[#lines + 1] = self.old_lines[l] or ""
	end
	util.set_lines(fbuf, lines)
	vim.bo[fbuf].tabstop = vim.bo[buf].tabstop
	local fns = self.ns
	self.oldhl:prepare(blk.first, blk.last)
	for i = 1, #lines do
		local l = blk.first + i - 1
		paint_row(fbuf, fns, i - 1, "DiffViewDelete", "DiffViewDeleteText", self.result.old_ranges[l], self.oldhl:line(l))
	end
	local ov = { buf = fbuf, a = a, below = below, first = blk.first, entering = true }
	self.overlay = ov
	local fwin = api.nvim_open_win(fbuf, true, {
		relative = "win",
		win = win,
		row = row,
		col = 0,
		width = geo.total,
		height = vis_rows,
		style = "minimal",
		focusable = true,
		zindex = 45,
	})
	ov.win = fwin
	ov.entering = false
	pcall(api.nvim__ns_set, fns, { wins = { win, fwin } })
	overlays[fwin] = { textoff = geo.textoff, first = blk.first }
	local wo = vim.wo[fwin]
	wo.wrap = geo.wrap
	wo.linebreak = false
	wo.breakindent = false
	wo.list = false
	wo.cursorline = false
	wo.scrolloff = 0
	wo.sidescrolloff = 0
	wo.winhighlight = "NormalFloat:Normal,EndOfBuffer:Normal"
	if geo.textoff > 0 then
		wo.number = true
		wo.numberwidth = math.max(1, math.min(20, geo.textoff))
		wo.statuscolumn = "%!v:lua.require'diff_view.single'.ostc()"
	end
	wo.winfixbuf = true
	local cur = at_end and #lines or 1
	api.nvim_win_set_cursor(fwin, { cur, 0 })
	if not geo.wrap and geo.leftcol > 0 then
		api.nvim_win_call(fwin, function()
			vim.fn.winrestview({ leftcol = geo.leftcol })
		end)
	end
	ov.view = api.nvim_win_call(win, vim.fn.winsaveview)
	self:_overlay_keys(fbuf)
	api.nvim_create_autocmd("WinLeave", {
		group = self.group,
		buffer = fbuf,
		callback = function()
			if self.overlay == ov and not ov.leaving then
				vim.schedule(function()
					if self.overlay == ov then
						self:_overlay_close()
					end
				end)
			end
		end,
	})
end

function V:_overlay_keys(fbuf)
	local function map(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = fbuf, nowait = true, silent = true, desc = "diff-view deleted lines" })
	end
	local function down()
		local ov = self.overlay
		if not ov then
			return
		end
		local l = api.nvim_win_get_cursor(ov.win)[1]
		if l < api.nvim_buf_line_count(ov.buf) then
			vim.cmd("normal! " .. vim.v.count1 .. "j")
		elseif ov.below then
			self:_overlay_exit(ov.below)
		end
	end
	local function up()
		local ov = self.overlay
		if not ov then
			return
		end
		local l = api.nvim_win_get_cursor(ov.win)[1]
		if l > 1 then
			vim.cmd("normal! " .. vim.v.count1 .. "k")
		elseif ov.a >= 1 then
			self:_overlay_exit(ov.a)
		end
	end
	local function back()
		local ov = self.overlay
		if not ov then
			return
		end
		self:_overlay_exit(ov.below or math.max(1, ov.a))
	end
	map("j", down)
	map("<Down>", down)
	map("k", up)
	map("<Up>", up)
	map("<Esc>", back)
	map("q", back)
	for _, k in ipairs(NOOP_KEYS) do
		vim.keymap.set("n", k, "<Nop>", { buffer = fbuf, nowait = true, silent = true })
	end
	vim.keymap.set("x", "p", "<Nop>", { buffer = fbuf, nowait = true, silent = true })
	vim.keymap.set("x", "d", "<Nop>", { buffer = fbuf, nowait = true, silent = true })
	vim.keymap.set("x", "c", "<Nop>", { buffer = fbuf, nowait = true, silent = true })
	vim.keymap.set("x", "x", "<Nop>", { buffer = fbuf, nowait = true, silent = true })
end

--- Leave the overlay to `lnum` in the pane.
function V:_overlay_exit(lnum)
	local ov = self.overlay
	if not ov then
		return
	end
	local col = 0
	if api.nvim_win_is_valid(ov.win) then
		col = api.nvim_win_get_cursor(ov.win)[2]
	end
	ov.leaving = true
	if api.nvim_win_is_valid(self.win) then
		api.nvim_set_current_win(self.win)
		local n = api.nvim_buf_line_count(self.buf)
		lnum = math.max(1, math.min(lnum, n))
		local len = #(api.nvim_buf_get_lines(self.buf, lnum - 1, lnum, false)[1] or "")
		api.nvim_win_set_cursor(self.win, { lnum, math.min(col, math.max(0, len - 1)) })
	end
	self:_overlay_close()
end

function V:_overlay_close()
	local ov = self.overlay
	if not ov then
		return
	end
	self.overlay = nil
	ov.leaving = true
	if ov.win then
		overlays[ov.win] = nil
	end
	if ov.win and api.nvim_win_is_valid(ov.win) then
		local in_float = api.nvim_get_current_win() == ov.win
		pcall(api.nvim_win_close, ov.win, true)
		if in_float and api.nvim_win_is_valid(self.win) then
			pcall(api.nvim_set_current_win, self.win)
		end
	end
	if api.nvim_buf_is_valid(ov.buf) and #vim.fn.win_findbuf(ov.buf) == 0 then
		pcall(api.nvim_buf_delete, ov.buf, { force = true })
	end
	if not self.closed then
		pcall(api.nvim__ns_set, self.ns, { wins = { self.win } })
	end
end

----------------------------------------------------------------------------------------

function V:buffers()
	return { self.buf }
end

function V:windows()
	return { self.win }
end

function V:close()
	if self.closed then
		return
	end
	self:_overlay_close()
	self.closed = true
	pcall(api.nvim_del_augroup_by_id, self.group)
	if self.ctl then
		self.ctl:close()
	end
	if by_win[self.win] == self then
		by_win[self.win] = nil
	end
	local bufs = {}
	if self.buf and api.nvim_buf_is_valid(self.buf) then
		bufs[1] = self.buf
	end
	diffctl.ns_free(self.ns, bufs)
	if self.mode == "edit" and self.buf then
		diffctl.gitlens(self.buf, false)
	end
	for _, b in ipairs(self.created) do
		diffctl.release(self.win, b)
	end
	restore_wo(self.win, self.saved_wo)
	if self.saved_soft then
		restore_wo(self.win, self.saved_soft)
		util.clear_soft_wrap(self.win)
	end
	if self.oldhl then
		self.oldhl:free()
	end
	if self.newhl then
		self.newhl:free()
	end
	self.result, self.comp, self.anchors, self.between = nil, nil, nil, nil
end

return M

-- Conflicts for :diffConflict (specs/conflicts.md). The real file buffer, with git's
-- conflict markers, is the single source of truth for both views:
--   single view: the real buffer, highlighted in place, edit freely + accept keys;
--   multi view:  ours | result | theirs read-only panes built from the buffer, accept only.
local api = vim.api
local util = require("diff_view.util")

local M = {}

local ns = api.nvim_create_namespace("diff_view_conflict")
local pane_ns = api.nvim_create_namespace("diff_view_conflict_panes")

M.ACTIONS = "<leader>ao ours │ <leader>at theirs │ <leader>ab both"
M.PLACEHOLDER = "⟨unresolved⟩"

----------------------------------------------------------------------------------------
-- Parsing
----------------------------------------------------------------------------------------

--- Marker kind of a line ("start" | "base" | "mid" | "finish") and its label.
--- Exactly seven marker characters, then end of line or a space (CR tolerated).
local function marker(line)
	local c = line:byte(1)
	if c == 60 then -- <
		local rest = line:match("^<<<<<<<(.*)$")
		if rest and (rest == "" or rest:match("^[ \r]")) then
			return "start", vim.trim(rest)
		end
	elseif c == 124 then -- |
		local rest = line:match("^|||||||(.*)$")
		if rest and (rest == "" or rest:match("^[ \r]")) then
			return "base", vim.trim(rest)
		end
	elseif c == 61 then -- =
		if line:match("^=======[ \r]*$") then
			return "mid", ""
		end
	elseif c == 62 then -- >
		local rest = line:match("^>>>>>>>(.*)$")
		if rest and (rest == "" or rest:match("^[ \r]")) then
			return "finish", vim.trim(rest)
		end
	end
end

---@class DVConflictBlock
---@field start integer        line of <<<<<<<
---@field finish integer       line of >>>>>>>
---@field mid integer          line of =======
---@field base_marker integer|nil line of |||||||
---@field ours integer[]       {s, e} (s > e: empty)
---@field base integer[]|nil   {s, e}
---@field theirs integer[]     {s, e}
---@field ours_label string
---@field theirs_label string
---@field base_label string|nil

--- Complete conflict blocks of `lines` (1-based). Partial or broken markers are ignored.
---@param lines string[]
---@return DVConflictBlock[]
function M.parse(lines)
	local blocks = {}
	local cur -- block being read
	local state -- "ours" | "base" | "theirs"
	for i = 1, #lines do
		local kind, label = marker(lines[i])
		if kind == "start" then
			-- a new start always restarts (an unfinished block before it is broken)
			cur = { start = i, ours_label = label }
			state = "ours"
		elseif cur then
			if kind == "base" and state == "ours" then
				cur.base_marker = i
				cur.base_label = label
				state = "base"
			elseif kind == "mid" and (state == "ours" or state == "base") then
				cur.mid = i
				state = "theirs"
			elseif kind == "finish" then
				if state == "theirs" then
					cur.finish = i
					cur.theirs_label = label
					local ours_end = (cur.base_marker or cur.mid) - 1
					cur.ours = { cur.start + 1, ours_end }
					if cur.base_marker then
						cur.base = { cur.base_marker + 1, cur.mid - 1 }
					end
					cur.theirs = { cur.mid + 1, i - 1 }
					blocks[#blocks + 1] = cur
				end
				cur, state = nil, nil -- a finish without ======= is broken: dropped
			end
			-- anything else inside a block is content (e.g. a second ======= in theirs)
		end
	end
	return blocks
end

--- True when any start or finish marker line is left.
---@param lines string[]
function M.has_markers(lines)
	for i = 1, #lines do
		local k = marker(lines[i])
		if k == "start" or k == "finish" then
			return true
		end
	end
	return false
end

local function slice(lines, range)
	local out = {}
	if range then
		for i = range[1], range[2] do
			out[#out + 1] = lines[i]
		end
	end
	return out
end

--- Lines replacing `block` for an accept.
---@param lines string[]
---@param block DVConflictBlock
---@param which "ours"|"theirs"|"both"
function M.resolution(lines, block, which)
	if which == "ours" then
		return slice(lines, block.ours)
	elseif which == "theirs" then
		return slice(lines, block.theirs)
	end
	local out = slice(lines, block.ours)
	vim.list_extend(out, slice(lines, block.theirs))
	return out
end

--- Explanation for conflicts without text blocks.
---@param entry { path: string, status: string, binary?: boolean }
---@return string[]
function M.describe(entry)
	local path = util.sanitize(entry.path or ""):gsub("\n", " ")
	local what = ({
		DU = "Deleted by us, modified by them.",
		UD = "Modified by us, deleted by them.",
		DD = "Deleted by both sides.",
		AU = "Added by us; git could not combine it with their side.",
		UA = "Added by them; git could not combine it with our side.",
		AA = "Added by both sides with different contents.",
		UU = "Modified by both sides.",
	})[entry.status or ""] or ("Unmerged (" .. tostring(entry.status) .. ").")
	local lines = { path, "" }
	if entry.binary then
		lines[#lines + 1] = "Binary file: " .. what
	else
		lines[#lines + 1] = what
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "This conflict has no text blocks to accept here."
	lines[#lines + 1] = "Resolve it outside diff-view, for example:"
	lines[#lines + 1] = "  git checkout --ours -- <path>    (keep our version)"
	lines[#lines + 1] = "  git checkout --theirs -- <path>  (keep their version)"
	lines[#lines + 1] = "  git rm -- <path>                 (delete it)"
	lines[#lines + 1] = "then stage it with git add."
	return lines
end

----------------------------------------------------------------------------------------
-- Shared helpers
----------------------------------------------------------------------------------------

local function buf_lines(buf)
	return api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function valid_win(win)
	return win and api.nvim_win_is_valid(win)
end

local function cursor(win)
	return api.nvim_win_get_cursor(win)[1]
end

local function set_cursor(win, lnum)
	if not valid_win(win) then
		return
	end
	local n = api.nvim_buf_line_count(api.nvim_win_get_buf(win))
	lnum = math.max(1, math.min(lnum, n))
	api.nvim_win_set_cursor(win, { lnum, 0 })
end

-- Start a new undo block so every accept is undone on its own.
local function undo_break(buf)
	api.nvim_buf_call(buf, function()
		vim.o.undolevels = vim.o.undolevels
	end)
end

--- Replace `block` in the real buffer with the chosen side (one undo step).
local function apply(buf, block, which)
	local lines = buf_lines(buf)
	local repl = M.resolution(lines, block, which)
	undo_break(buf)
	api.nvim_buf_set_lines(buf, block.start - 1, block.finish, false, repl)
	return repl
end

-- Attach to the real buffer and call `fn` (debounced) after every change.
local function watch(self, buf, ms)
	local call, _, close = util.debounce(ms, function()
		if not self.closed then
			self:render()
		end
	end)
	self._close_debounce = close
	api.nvim_buf_attach(buf, false, {
		on_lines = function()
			if self.closed then
				return true
			end
			call()
		end,
		on_reload = function()
			if not self.closed then
				call()
			end
		end,
		on_detach = function() end,
	})
end

local function ns_scope(win, nsid)
	if api.nvim_win_add_ns then
		pcall(api.nvim_win_add_ns, win, nsid)
	end
end

local function ns_unscope(win, nsid)
	if api.nvim_win_remove_ns and valid_win(win) then
		pcall(api.nvim_win_remove_ns, win, nsid)
	end
end

-- Block whose [s, s+c-1] contains lnum; empty ranges match on their insert position.
local function find_range(ranges, lnum)
	for i, r in ipairs(ranges) do
		local s, c = r[1], r[2]
		if c > 0 then
			if lnum >= s and lnum <= s + c - 1 then
				return i
			end
		elseif lnum == s or lnum == s - 1 then
			return i
		end
	end
end

----------------------------------------------------------------------------------------
-- Single view
----------------------------------------------------------------------------------------

---@class DVConflictSingle
local Single = {}
Single.__index = Single

--- Real buffer in `win`, highlighted in place.
---@param o { win: integer, buf: integer, opts?: table }
function M.open_single(o)
	local opts = o.opts or require("diff_view.config").options
	local self = setmetatable({ win = o.win, buf = o.buf, opts = opts, blocks = {}, closed = false }, Single)
	util.set_win_buf(o.win, o.buf)
	ns_scope(o.win, ns)
	watch(self, o.buf, opts.edit_debounce_ms or 120)
	self:render()
	return self
end

function Single:render()
	if self.closed or not api.nvim_buf_is_valid(self.buf) then
		return
	end
	local buf = self.buf
	self.blocks = M.parse(buf_lines(buf))
	api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	local function hl(s, e, group, prio) -- 1-based inclusive line range
		if s > e then
			return
		end
		api.nvim_buf_set_extmark(buf, ns, s - 1, 0, {
			end_row = e,
			end_col = 0,
			hl_group = group,
			hl_eol = true,
			priority = prio or 90,
		})
	end
	for _, b in ipairs(self.blocks) do
		hl(b.start, b.start, "DiffViewMarker", 95)
		hl(b.ours[1], b.ours[2], "DiffViewOurs")
		if b.base_marker then
			hl(b.base_marker, b.base_marker, "DiffViewMarker", 95)
			hl(b.base[1], b.base[2], "DiffViewBase")
		end
		hl(b.mid, b.mid, "DiffViewMarker", 95)
		hl(b.theirs[1], b.theirs[2], "DiffViewTheirs")
		hl(b.finish, b.finish, "DiffViewMarker", 95)
		api.nvim_buf_set_extmark(buf, ns, b.start - 1, 0, {
			virt_lines = { { { M.ACTIONS, "DiffViewActions" } } },
			virt_lines_above = true,
		})
	end
	-- A block on line 1 has its action line above the buffer: show it (topfill).
	local first = self.blocks[1]
	if first and first.start == 1 and valid_win(self.win) and api.nvim_win_get_buf(self.win) == buf then
		pcall(api.nvim_win_call, self.win, function()
			if vim.fn.line("w0") == 1 then
				vim.fn.winrestview({ topfill = 1 })
			end
		end)
	end
end

function Single:_cursor()
	if not valid_win(self.win) then
		return 1
	end
	return cursor(self.win)
end

function Single:_block_at(lnum)
	for i, b in ipairs(self.blocks) do
		if lnum >= b.start and lnum <= b.finish then
			return i, b
		end
	end
end

---@param which "ours"|"theirs"|"both"
---@return boolean
function Single:accept(which)
	if self.closed then
		return false
	end
	self.blocks = M.parse(buf_lines(self.buf))
	local _, b = self:_block_at(self:_cursor())
	if not b then
		return false
	end
	apply(self.buf, b, which)
	self:render()
	set_cursor(self.win, b.start)
	return true
end

function Single:_jump(dir)
	self.blocks = M.parse(buf_lines(self.buf))
	local lnum = self:_cursor()
	if dir > 0 then
		for _, b in ipairs(self.blocks) do
			if b.start > lnum then
				set_cursor(self.win, b.start)
				return true
			end
		end
	else
		for i = #self.blocks, 1, -1 do
			local b = self.blocks[i]
			if b.start < lnum then
				set_cursor(self.win, b.start)
				return true
			end
		end
	end
	return false
end

function Single:next_change()
	return self:_jump(1)
end

function Single:prev_change()
	return self:_jump(-1)
end

function Single:cursor_line()
	return self:_cursor()
end

function Single:set_cursor_line(lnum)
	set_cursor(self.win, lnum)
end

function Single:unresolved()
	return #M.parse(buf_lines(self.buf))
end

function Single:buffers()
	return { self.buf }
end

function Single:windows()
	return { self.win }
end

function Single:close()
	if self.closed then
		return
	end
	self.closed = true
	if self._close_debounce then
		self._close_debounce()
	end
	if api.nvim_buf_is_valid(self.buf) then
		api.nvim_buf_clear_namespace(self.buf, ns, 0, -1)
	end
	ns_unscope(self.win, ns)
end

----------------------------------------------------------------------------------------
-- Multi view (ours | result | theirs)
----------------------------------------------------------------------------------------

--- Pane contents and the block ranges in each pane, from the buffer lines.
--- ranges: { ours = {{s, c}...}, result = ..., theirs = ... } per block, plus the text
--- segments mapping buffer lines to pane lines.
function M.build_panes(lines)
	local blocks = M.parse(lines)
	local ours, result, theirs = {}, {}, {}
	local segs = {} -- { kind = "text"|"block", buf_s, n | block, o, r, t = {s, c} }
	local ranges = { ours = {}, result = {}, theirs = {} }
	local pos = 1
	local function text(upto)
		if upto >= pos then
			segs[#segs + 1] = {
				kind = "text",
				buf_s = pos,
				n = upto - pos + 1,
				o = #ours + 1,
				r = #result + 1,
				t = #theirs + 1,
			}
			for i = pos, upto do
				ours[#ours + 1] = lines[i]
				result[#result + 1] = lines[i]
				theirs[#theirs + 1] = lines[i]
			end
		end
	end
	for _, b in ipairs(blocks) do
		text(b.start - 1)
		local o = { #ours + 1, 0 }
		for i = b.ours[1], b.ours[2] do
			ours[#ours + 1] = lines[i]
			o[2] = o[2] + 1
		end
		local t = { #theirs + 1, 0 }
		for i = b.theirs[1], b.theirs[2] do
			theirs[#theirs + 1] = lines[i]
			t[2] = t[2] + 1
		end
		local r = { #result + 1, 0, base = b.base ~= nil }
		if b.base then
			for i = b.base[1], b.base[2] do
				result[#result + 1] = lines[i]
				r[2] = r[2] + 1
			end
		else
			result[#result + 1] = M.PLACEHOLDER
			r[2] = 1
		end
		segs[#segs + 1] = { kind = "block", block = b, o = o, r = r, t = t }
		ranges.ours[#ranges.ours + 1] = o
		ranges.result[#ranges.result + 1] = r
		ranges.theirs[#ranges.theirs + 1] = t
		pos = b.finish + 1
	end
	text(#lines)
	return { blocks = blocks, ours = ours, result = result, theirs = theirs, segs = segs, ranges = ranges }
end

-- Connector/scroll blocks (unified convention) between two panes' ranges.
local function link_blocks(left, right)
	local out = {}
	for i = 1, #left do
		local l, r = left[i], right[i]
		local kind = l[2] == 0 and "add" or (r[2] == 0 and "delete" or "change")
		out[i] = {
			l[2] > 0 and l[1] or l[1] - 1,
			l[2],
			r[2] > 0 and r[1] or r[1] - 1,
			r[2],
			kind = kind,
		}
	end
	return out
end

---@class DVConflictMulti
local Multi = {}
Multi.__index = Multi

local PANES = { "ours", "result", "theirs" }

---@param o { ours_win: integer, gutter1_win?: integer, result_win: integer, gutter2_win?: integer, theirs_win: integer, buf: integer, opts?: table }
function M.open_multi(o)
	local opts = o.opts or require("diff_view.config").options
	local self = setmetatable({
		buf = o.buf,
		opts = opts,
		wins = { ours = o.ours_win, result = o.result_win, theirs = o.theirs_win },
		gutters = { o.gutter1_win, o.gutter2_win },
		bufs = {},
		closed = false,
		tick = -1,
	}, Multi)
	local name = api.nvim_buf_get_name(o.buf)
	local rel = name ~= "" and vim.fn.fnamemodify(name, ":t") or "conflict"
	local ft = vim.bo[o.buf].filetype
	self.augroup = api.nvim_create_augroup("diff_view_conflict_multi_" .. o.buf, { clear = true })
	for _, p in ipairs(PANES) do
		local b = util.scratch(p .. "/" .. rel, ft)
		vim.bo[b].buftype = "acwrite" -- :w runs BufWriteCmd (writes the real file)
		vim.bo[b].readonly = false -- 'readonly' would stop :w before BufWriteCmd; still nomodifiable
		self.bufs[p] = b
		api.nvim_create_autocmd("BufWriteCmd", {
			group = self.augroup,
			buffer = b,
			nested = true, -- the real buffer's BufWritePre/Post (formatters, refresh) must run
			callback = function()
				self:write()
			end,
		})
		util.set_win_buf(self.wins[p], b)
		ns_scope(self.wins[p], pane_ns)
	end
	watch(self, o.buf, opts.edit_debounce_ms or 120)
	self:render()
	-- connectors and synced scrolling (built by the views module)
	local okc, connector = pcall(require, "diff_view.connector")
	local oks, scrollsync = pcall(require, "diff_view.scrollsync")
	local b1 = link_blocks(self.data.ranges.ours, self.data.ranges.result)
	local b2 = link_blocks(self.data.ranges.result, self.data.ranges.theirs)
	if okc then
		if valid_win(o.gutter1_win) then
			self.conn1 = connector.new({
				gutter_win = o.gutter1_win,
				left_win = o.ours_win,
				right_win = o.result_win,
				fill = { left = "DiffViewOurs", right = "DiffViewOurs" },
			})
			self.conn1:set_blocks(b1)
		end
		if valid_win(o.gutter2_win) then
			self.conn2 = connector.new({
				gutter_win = o.gutter2_win,
				left_win = o.result_win,
				right_win = o.theirs_win,
				fill = { left = "DiffViewTheirs", right = "DiffViewTheirs" },
			})
			self.conn2:set_blocks(b2)
		end
	end
	if oks then
		self.sync1 = scrollsync.new({ left_win = o.ours_win, right_win = o.result_win, blocks = b1 })
		self.sync2 = scrollsync.new({ left_win = o.result_win, right_win = o.theirs_win, blocks = b2 })
	end
	return self
end

--- :w in any pane writes the real file.
function Multi:write()
	local ok, err = pcall(api.nvim_buf_call, self.buf, function()
		vim.cmd("write")
	end)
	for _, b in pairs(self.bufs) do
		if api.nvim_buf_is_valid(b) then
			vim.bo[b].modified = false
		end
	end
	if not ok then
		util.notify(tostring(err), vim.log.levels.ERROR)
	end
end

function Multi:render()
	if self.closed or not api.nvim_buf_is_valid(self.buf) then
		return
	end
	self.tick = api.nvim_buf_get_changedtick(self.buf)
	local data = M.build_panes(buf_lines(self.buf))
	self.data = data
	for _, p in ipairs(PANES) do
		local b = self.bufs[p]
		if api.nvim_buf_is_valid(b) then
			local win = self.wins[p]
			local view = valid_win(win) and api.nvim_win_call(win, vim.fn.winsaveview) or nil
			util.set_lines(b, data[p])
			api.nvim_buf_clear_namespace(b, pane_ns, 0, -1)
			for _, r in ipairs(data.ranges[p]) do
				if r[2] > 0 then
					local group = p == "ours" and "DiffViewOurs"
						or p == "theirs" and "DiffViewTheirs"
						or (r.base and "DiffViewBase" or "DiffViewMarker")
					api.nvim_buf_set_extmark(b, pane_ns, r[1] - 1, 0, {
						end_row = r[1] - 1 + r[2],
						end_col = 0,
						hl_group = group,
						hl_eol = true,
						priority = 90,
					})
				end
			end
			if view then
				pcall(api.nvim_win_call, win, function()
					vim.fn.winrestview(view)
				end)
			end
		end
	end
	if self.conn1 or self.sync1 then
		local b1 = link_blocks(data.ranges.ours, data.ranges.result)
		local b2 = link_blocks(data.ranges.result, data.ranges.theirs)
		if self.conn1 then
			self.conn1:set_blocks(b1)
		end
		if self.conn2 then
			self.conn2:set_blocks(b2)
		end
		if self.sync1 then
			self.sync1:set_blocks(b1)
		end
		if self.sync2 then
			self.sync2:set_blocks(b2)
		end
	end
end

function Multi:_fresh()
	if api.nvim_buf_is_valid(self.buf) and api.nvim_buf_get_changedtick(self.buf) ~= self.tick then
		self:render()
	end
end

-- The pane the cursor is in (current window, else the result pane).
function Multi:_pane()
	local cur = api.nvim_get_current_win()
	for _, p in ipairs(PANES) do
		if self.wins[p] == cur then
			return p
		end
	end
	return "result"
end

---@param which "ours"|"theirs"|"both"
function Multi:accept(which)
	if self.closed then
		return false
	end
	self:_fresh()
	local p = self:_pane()
	local win = self.wins[p]
	if not valid_win(win) then
		return false
	end
	local i = find_range(self.data.ranges[p], cursor(win))
	if not i then
		return false
	end
	local b = self.data.blocks[i]
	local start = self.data.ranges[p][i][1]
	apply(self.buf, b, which)
	self:render()
	set_cursor(win, start)
	return true
end

function Multi:_jump(dir)
	self:_fresh()
	local p = self:_pane()
	local win = self.wins[p]
	if not valid_win(win) then
		return false
	end
	local lnum = cursor(win)
	local ranges = self.data.ranges[p]
	local target
	if dir > 0 then
		for i, r in ipairs(ranges) do
			if r[1] > lnum then
				target = i
				break
			end
		end
	else
		for i = #ranges, 1, -1 do
			if ranges[i][1] < lnum then
				target = i
				break
			end
		end
	end
	if not target then
		return false
	end
	for _, q in ipairs(PANES) do
		set_cursor(self.wins[q], self.data.ranges[q][target][1])
	end
	return true
end

function Multi:next_change()
	return self:_jump(1)
end

function Multi:prev_change()
	return self:_jump(-1)
end

--- Cursor position as a line of the real buffer.
function Multi:cursor_line()
	self:_fresh()
	local p = self:_pane()
	local win = self.wins[p]
	if not valid_win(win) then
		return nil
	end
	local lnum = cursor(win)
	local key = p == "ours" and "o" or p == "theirs" and "t" or "r"
	for _, s in ipairs(self.data.segs) do
		if s.kind == "text" then
			if lnum >= s[key] and lnum < s[key] + s.n then
				return s.buf_s + (lnum - s[key])
			end
		else
			local r = s[key]
			if lnum >= r[1] and lnum <= r[1] + math.max(r[2], 1) - 1 then
				return s.block.start
			end
		end
	end
	return nil
end

--- Put every pane's cursor at the pane line matching buffer line `lnum`.
function Multi:set_cursor_line(lnum)
	self:_fresh()
	for _, p in ipairs(PANES) do
		local key = p == "ours" and "o" or p == "theirs" and "t" or "r"
		local target
		for _, s in ipairs(self.data.segs) do
			if s.kind == "text" then
				if lnum >= s.buf_s and lnum < s.buf_s + s.n then
					target = s[key] + (lnum - s.buf_s)
					break
				end
			elseif lnum >= s.block.start and lnum <= s.block.finish then
				target = s[key][1]
				break
			end
		end
		if target then
			set_cursor(self.wins[p], target)
		end
	end
end

function Multi:unresolved()
	self:_fresh()
	return #self.data.blocks
end

function Multi:buffers()
	local out = {}
	for _, p in ipairs(PANES) do
		if api.nvim_buf_is_valid(self.bufs[p]) then
			out[#out + 1] = self.bufs[p]
		end
	end
	return out
end

function Multi:windows()
	return { self.wins.ours, self.wins.result, self.wins.theirs }
end

function Multi:close()
	if self.closed then
		return
	end
	self.closed = true
	if self._close_debounce then
		self._close_debounce()
	end
	for _, obj in ipairs({ self.conn1, self.conn2, self.sync1, self.sync2 }) do
		pcall(obj.close, obj)
	end
	pcall(api.nvim_del_augroup_by_id, self.augroup)
	for _, p in ipairs(PANES) do
		ns_unscope(self.wins[p], pane_ns)
		local b = self.bufs[p]
		if b and api.nvim_buf_is_valid(b) then
			pcall(api.nvim_buf_delete, b, { force = true })
		end
	end
end

M._ns = ns
M._pane_ns = pane_ns
M._marker = marker

return M

-- History list for :diffLog (specs/diff-log.md): every commit that changed the file,
-- newest first, following renames. Streams one `git log --follow -z`; the list renders
-- as commits arrive. Highlights come from a decoration provider (visible rows only).
local api = vim.api
local util = require("diff_view.util")
local git = require("diff_view.git")

local M = {}

local ns = api.nvim_create_namespace("diff_view_log")
local active = {} ---@type table<integer, table> buf -> Log

local RS, US = "\30", "\31"
local FORMAT = "--format=%x1e%H%x1f%h%x1f%P%x1f%an%x1f%at%x1f%cn%x1f%ct%x1f%s"

local LOADING_HISTORY = "Loading history…"
local LOADING_BRANCHES = "  loading branches…"
local NO_BRANCH = "  (no branch)"

local function clean(s)
	return (util.sanitize(s or ""):gsub("[\n\t]", " "))
end

---@class DVLogCommit
---@field hash string
---@field short string
---@field parents string[]
---@field author string
---@field author_time integer
---@field committer string
---@field committer_time integer
---@field subject string
---@field path string
---@field old_path string|nil
---@field prev DVLogCommit|nil
---@field branches string[]|nil  nil = not known yet

--- Parse one record (text after the record separator). Returns commit fields and the
--- name-status entry { status, path, old_path } (or nil for merges without one).
function M.parse_record(rec)
	local nul = rec:find("\0", 1, true)
	local head = nul and rec:sub(1, nul - 1) or rec
	local f = vim.split(head, US, { plain = true })
	if #f < 8 or not f[1]:match("^%x+$") then
		return nil
	end
	local c = {
		hash = f[1],
		short = f[2],
		parents = f[3] ~= "" and vim.split(f[3], " ", { plain = true, trimempty = true }) or {},
		author = clean(f[4]),
		author_time = tonumber(f[5]) or 0,
		committer = clean(f[6]),
		committer_time = tonumber(f[7]) or 0,
		subject = clean(table.concat(f, US, 8)),
	}
	local entry
	if nul then
		local rest = rec:sub(nul + 1):gsub("^\n", "")
		local tok = vim.split(rest, "\0", { plain = true })
		local st = tok[1]
		if st and st ~= "" then
			local k = st:sub(1, 1)
			if (k == "R" or k == "C") and tok[3] then
				entry = { status = k, old_path = tok[2], path = tok[3] }
			elseif tok[2] then
				entry = { status = k, path = tok[2] }
			end
		end
	end
	return c, entry
end

---@class DVLog
local Log = {}
Log.__index = Log

--- Lines and line kinds of one commit block.
local function block_lines(c, last)
	local lines = { c.short, "  Author: " .. c.author, "  Date: " .. util.date_line(c.author_time) }
	local kinds = { "hash", "author", "date" }
	if c.branches == nil then
		lines[#lines + 1] = LOADING_BRANCHES
		kinds[#kinds + 1] = "dim"
	elseif #c.branches == 0 then
		lines[#lines + 1] = NO_BRANCH
		kinds[#kinds + 1] = "dim"
	else
		for _, b in ipairs(c.branches) do
			lines[#lines + 1] = "  " .. clean(b)
			kinds[#kinds + 1] = "branch"
		end
	end
	if not last then
		lines[#lines + 1] = ""
		kinds[#kinds + 1] = "blank"
	end
	return lines, kinds
end

---@param o { root: string, path: string, buf: integer, win: integer, opts?: table, state?: table, on_select?: fun(c: DVLogCommit), on_empty?: fun() }
---@return DVLog
function M.open(o)
	local opts = o.opts or require("diff_view.config").options
	local self = setmetatable({
		root = o.root,
		path = o.path,
		buf = o.buf,
		win = o.win,
		opts = opts,
		on_select = o.on_select,
		on_empty = o.on_empty,
		restore = o.state,
		list = {},
		by_hash = {},
		starts = {}, -- first line of each block (1-based)
		kinds = {},
		lines = {},
		selected = nil,
		pending = "",
		cur_path = o.path,
		done = false,
		closed = false,
		fetching = {},
	}, Log)
	active[o.buf] = self
	self:_set_all({ LOADING_HISTORY }, { "dim" })
	local select_later, cancel_select, close_select = util.debounce(opts.preview_debounce_ms or 60, function()
		self:_select_cursor()
	end)
	self._select_later, self._cancel_select, self._close_select = select_later, cancel_select, close_select
	self.augroup = api.nvim_create_augroup("diff_view_log_" .. o.buf, { clear = true })
	api.nvim_create_autocmd("CursorMoved", {
		group = self.augroup,
		buffer = o.buf,
		callback = function()
			local i = self:_index_at(self:_cursor())
			if i and i ~= self.selected then
				select_later()
			end
		end,
	})
	api.nvim_create_autocmd({ "WinScrolled", "WinResized" }, {
		group = self.augroup,
		callback = function()
			self:_fetch_visible()
		end,
	})
	self.proc = git.stream(o.root, {
		"log",
		"--follow",
		"-z",
		"-M",
		"--no-ext-diff",
		"--no-textconv",
		"--name-status",
		FORMAT,
		"--",
		o.path,
	}, {
		on_chunk = function(data)
			self:_feed(data, false)
		end,
		on_exit = function()
			self:_feed("", true)
		end,
	})
	return self
end

function Log:_cursor()
	if self.win and api.nvim_win_is_valid(self.win) and api.nvim_win_get_buf(self.win) == self.buf then
		return api.nvim_win_get_cursor(self.win)[1]
	end
	return self.starts[self.selected or 1] or 1
end

function Log:_set_cursor(lnum)
	if self.win and api.nvim_win_is_valid(self.win) and api.nvim_win_get_buf(self.win) == self.buf then
		lnum = math.max(1, math.min(lnum, api.nvim_buf_line_count(self.buf)))
		api.nvim_win_set_cursor(self.win, { lnum, 0 })
	end
end

--- Commit index for a buffer line (binary search over block starts).
function Log:_index_at(lnum)
	local starts = self.starts
	local lo, hi, ans = 1, #starts, nil
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		if starts[mid] <= lnum then
			ans = mid
			lo = mid + 1
		else
			hi = mid - 1
		end
	end
	return ans
end

function Log:_set_all(lines, kinds)
	self.lines, self.kinds = lines, kinds
	if api.nvim_buf_is_valid(self.buf) then
		util.set_lines(self.buf, lines)
	end
end

-- Append newly parsed commits to the buffer.
function Log:_append(new)
	if #new == 0 then
		return
	end
	local first = #self.list == #new -- first batch replaces the loading line
	if first then
		self.lines, self.kinds = {}, {}
	end
	local add_lines, add_kinds = {}, {}
	local line = #self.lines + 1
	for n, c in ipairs(new) do
		local i = #self.list - #new + n
		self.starts[i] = line
		local l, k = block_lines(c, false)
		vim.list_extend(add_lines, l)
		vim.list_extend(add_kinds, k)
		line = line + #l
	end
	vim.list_extend(self.lines, add_lines)
	vim.list_extend(self.kinds, add_kinds)
	if api.nvim_buf_is_valid(self.buf) then
		if first then
			util.set_lines(self.buf, add_lines)
		else
			util.set_lines(self.buf, add_lines, -1, -1)
		end
	end
end

function Log:_feed(data, eof)
	if self.closed then
		return
	end
	self.pending = self.pending .. data
	local new = {}
	while true do
		local s = self.pending:find(RS, 1, true)
		if not s then
			break
		end
		local e = self.pending:find(RS, s + 1, true)
		if not e and not eof then
			-- keep the partial record
			self.pending = self.pending:sub(s)
			break
		end
		local rec = self.pending:sub(s + 1, (e or 0) - 1)
		self.pending = e and self.pending:sub(e) or ""
		local c, entry = M.parse_record(rec)
		if c and not self.by_hash[c.hash] then
			if entry then
				c.path = entry.path
				c.old_path = entry.old_path
				self.cur_path = entry.old_path or entry.path
			else
				c.path = self.cur_path
			end
			local prev = self.list[#self.list]
			if prev then
				prev.prev = c
			end
			self.list[#self.list + 1] = c
			self.by_hash[c.hash] = c
			new[#new + 1] = c
		end
		if not e then
			break
		end
	end
	self:_append(new)
	if #new > 0 then
		self:_after_new()
	end
	if eof then
		self.done = true
		self.proc = nil
		self:_finish()
	end
end

function Log:_after_new()
	if self.selected then
		self:_fetch_visible()
		return
	end
	local target
	if self.restore and self.restore.hash then
		local c = self.by_hash[self.restore.hash]
		if c then
			for i, x in ipairs(self.list) do
				if x == c then
					target = i
					break
				end
			end
		end
	else
		target = 1
	end
	if target then
		local off = (self.restore and self.restore.offset) or 0
		self:_set_cursor(self.starts[target] + off)
		if self.restore and self.restore.topline and self.win and api.nvim_win_is_valid(self.win) then
			local top = self.restore.topline
			pcall(api.nvim_win_call, self.win, function()
				vim.fn.winrestview({ topline = top })
			end)
		end
		self.restore = nil
		self:_select(target)
	end
	self:_fetch_visible()
end

function Log:_finish()
	if #self.list == 0 then
		self:_set_all({ "No history for this file" }, { "dim" })
		if self.on_empty then
			self.on_empty()
		end
		return
	end
	-- drop the trailing blank line of the last block
	if self.kinds[#self.kinds] == "blank" then
		self.lines[#self.lines] = nil
		self.kinds[#self.kinds] = nil
		if api.nvim_buf_is_valid(self.buf) then
			util.set_lines(self.buf, {}, #self.lines, #self.lines + 1)
		end
	end
	if not self.selected then
		self.restore = nil
		self:_set_cursor(1)
		self:_select(1)
	end
	self:_branches()
end

function Log:_select(i)
	local c = self.list[i]
	if not c then
		return
	end
	self.selected = i
	if self.on_select then
		self.on_select(c)
	end
end

function Log:_select_cursor()
	if self.closed then
		return
	end
	local i = self:_index_at(self:_cursor())
	if i and i ~= self.selected then
		self:_select(i)
	end
end

----------------------------------------------------------------------------------------
-- Branch lines
----------------------------------------------------------------------------------------

local function branches_mod()
	local ok, mod = pcall(require, "diff_view.branches")
	return ok and mod or nil
end

-- Replace the lines of block i after its branch list changed.
function Log:_update_block(i)
	local c = self.list[i]
	if not c or not api.nvim_buf_is_valid(self.buf) then
		return
	end
	local last = i == #self.list and self.done
	local s = self.starts[i]
	local e = (self.starts[i + 1] or (#self.lines + 1)) - 1 -- inclusive
	local l, k = block_lines(c, last)
	local cur = self:_cursor()
	local ci = self:_index_at(cur)
	local off = ci and (cur - self.starts[ci]) or 0
	util.set_lines(self.buf, l, s - 1, e)
	local new_lines, new_kinds = {}, {}
	for x = 1, s - 1 do
		new_lines[x], new_kinds[x] = self.lines[x], self.kinds[x]
	end
	for x = 1, #l do
		new_lines[#new_lines + 1], new_kinds[#new_kinds + 1] = l[x], k[x]
	end
	for x = e + 1, #self.lines do
		new_lines[#new_lines + 1], new_kinds[#new_kinds + 1] = self.lines[x], self.kinds[x]
	end
	self.lines, self.kinds = new_lines, new_kinds
	local delta = #l - (e - s + 1)
	if delta ~= 0 then
		for x = i + 1, #self.list do
			self.starts[x] = self.starts[x] + delta
		end
	end
	if ci then
		self:_set_cursor(self.starts[ci] + math.min(off, (self.starts[ci + 1] or (#self.lines + 1)) - self.starts[ci] - 1))
	end
end

function Log:_rerender_all()
	local lines, kinds = {}, {}
	for i, c in ipairs(self.list) do
		self.starts[i] = #lines + 1
		local l, k = block_lines(c, i == #self.list)
		vim.list_extend(lines, l)
		vim.list_extend(kinds, k)
	end
	local cur = self:_cursor()
	local ci = self:_index_at(cur)
	local off = ci and (cur - self.starts[ci]) or 0
	self:_set_all(lines, kinds)
	if ci then
		self:_set_cursor(self.starts[ci] + off)
	end
end

function Log:_branches()
	local mod = branches_mod()
	if not mod then
		return
	end
	if mod.available and mod.available() and mod.index then
		local hashes = {}
		for i, c in ipairs(self.list) do
			hashes[i] = c.hash
		end
		self.bi = mod.index(self.root, hashes, function(results)
			if self.closed then
				return
			end
			self.bi = nil
			if not results then
				self.fallback = true
				self:_fetch_visible()
				return
			end
			for _, c in ipairs(self.list) do
				c.branches = results[c.hash] or {}
			end
			self:_rerender_all()
		end)
	else
		self.fallback = true
		self:_fetch_visible()
	end
end

-- Fallback: one `for-each-ref --contains` per visible commit, cached.
function Log:_fetch_visible()
	if not self.fallback or self.closed or not self.done then
		return
	end
	if not (self.win and api.nvim_win_is_valid(self.win) and api.nvim_win_get_buf(self.win) == self.buf) then
		return
	end
	local mod = branches_mod()
	if not (mod and mod.contains) then
		return
	end
	local top, bot = vim.fn.line("w0", self.win), vim.fn.line("w$", self.win)
	local first, last = self:_index_at(top) or 1, self:_index_at(bot) or 1
	for i = first, last do
		local c = self.list[i]
		if c and c.branches == nil and not self.fetching[c.hash] then
			self.fetching[c.hash] = true
			mod.contains(self.root, c.hash, function(list)
				self.fetching[c.hash] = nil
				if self.closed then
					return
				end
				c.branches = list or {}
				for j, x in ipairs(self.list) do
					if x == c then
						self:_update_block(j)
						break
					end
				end
			end)
		end
	end
end

----------------------------------------------------------------------------------------
-- Public methods
----------------------------------------------------------------------------------------

function Log:_jump(delta)
	local i = self:_index_at(self:_cursor())
	if not i then
		return false
	end
	local target = i + delta
	if target < 1 or target > #self.list then
		return false
	end
	self._cancel_select()
	self:_set_cursor(self.starts[target])
	self:_select(target)
	return true
end

--- Next (older) commit.
function Log:next_commit()
	return self:_jump(1)
end

--- Previous (newer) commit.
function Log:prev_commit()
	return self:_jump(-1)
end

--- Put the cursor on the selected commit unless it is already inside that commit's
--- block (the side menu was reopened). Returns the cursor row.
function Log:reveal_selected()
	if not (self.win and api.nvim_win_is_valid(self.win) and api.nvim_win_get_buf(self.win) == self.buf) then
		return nil
	end
	local i = self.selected
	local s = i and self.starts[i]
	if not s then
		return nil
	end
	local cur = self:_cursor()
	if self:_index_at(cur) ~= i then
		self:_set_cursor(s)
		cur = s
	end
	return cur
end

---@return DVLogCommit|nil
function Log:current()
	return self.list[self.selected or 0]
end

---@return DVLogCommit[]
function Log:commits()
	return self.list
end

--- Small state to restore the list later (log.open{ state = ... }).
function Log:state()
	local c = self:current()
	if not c then
		return self.restore
	end
	local cur = self:_cursor()
	local i = self:_index_at(cur)
	local topline
	if self.win and api.nvim_win_is_valid(self.win) then
		topline = vim.fn.line("w0", self.win)
	end
	return {
		hash = c.hash,
		offset = i and self.list[i] == c and (cur - self.starts[i]) or 0,
		topline = topline,
	}
end

function Log:is_done()
	return self.done
end

function Log:close()
	if self.closed then
		return
	end
	self.closed = true
	active[self.buf] = nil
	if self.proc then
		self.proc:kill()
		self.proc = nil
	end
	if self.bi and self.bi.cancel then
		pcall(self.bi.cancel, self.bi)
	end
	self._close_select()
	pcall(api.nvim_del_augroup_by_id, self.augroup)
end

----------------------------------------------------------------------------------------
-- Highlights (visible rows only)
----------------------------------------------------------------------------------------

local function mark(buf, row, col, end_col, group)
	api.nvim_buf_set_extmark(buf, ns, row, col, { end_col = end_col, hl_group = group, ephemeral = true })
end

api.nvim_set_decoration_provider(ns, {
	on_win = function(_, _, buf)
		return active[buf] ~= nil
	end,
	on_range = function(_, _, buf, srow, _, erow, ecol)
		local self = active[buf]
		if not self then
			return
		end
		local last = (ecol == 0 and erow > srow) and erow - 1 or erow
		for row = srow, last do
			local kind = self.kinds[row + 1]
			local line = self.lines[row + 1]
			if kind and line then
				local len = #line
				if kind == "hash" then
					mark(buf, row, 0, len, "DiffViewLogHash")
				elseif kind == "author" then
					mark(buf, row, 0, 10, "DiffViewDim")
					mark(buf, row, 10, len, "DiffViewLogAuthor")
				elseif kind == "date" then
					mark(buf, row, 0, 8, "DiffViewDim")
					mark(buf, row, 8, len, "DiffViewLogDate")
				elseif kind == "branch" then
					mark(buf, row, 2, len, "DiffViewLogBranch")
				elseif kind == "dim" then
					mark(buf, row, 0, len, "DiffViewDim")
				end
			end
		end
	end,
})

M._ns = ns
M._active = active

return M

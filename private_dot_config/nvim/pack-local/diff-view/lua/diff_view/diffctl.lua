-- Diff controller for one file shown in a view: keeps the engine documents, follows
-- edits of an editable buffer through nvim_buf_attach on_lines (changed ranges are
-- merged and spliced in at re-diff time), re-diffs after `edit_debounce_ms` and hands
-- each result to the view. Also owns the pool of per-pane extmark namespaces.
local api = vim.api
local util = require("diff_view.util")

local M = {}

----------------------------------------------------------------------------------------
-- Namespace pool: namespaces are never freed by Neovim, so views reuse them.
----------------------------------------------------------------------------------------
local free_ns, ns_count = {}, 0
local scoped = {} ---@type table<integer, integer[]> namespace -> the windows it is scoped to

-- The windows plus their sticky-scroll floats (pack-local/sticky-scroll): a sticky line
-- shows the pane's line with its syntax colours (painted here); the diff colours are
-- drawn plain there (layout's w:sticky_scroll_plain).
local function with_sticky(wins)
	local ss = package.loaded["sticky_scroll"]
	if not (type(ss) == "table" and ss.floats) then
		return wins
	end
	local out = {}
	for _, w in ipairs(wins) do
		out[#out + 1] = w
		for _, f in ipairs(ss.floats(w)) do
			out[#out + 1] = f
		end
	end
	return out
end

--- Scope namespace `ns` to `wins` (and their sticky lines, kept up to date).
---@param ns integer
---@param wins integer[]
function M.scope(ns, wins)
	scoped[ns] = wins
	pcall(api.nvim__ns_set, ns, { wins = with_sticky(wins) })
end

api.nvim_create_autocmd("User", {
	group = api.nvim_create_augroup("diff_view_sticky_scroll", { clear = true }),
	pattern = "StickyScrollFloats",
	desc = "diff-view: sticky lines of a pane share its window-scoped highlights",
	callback = function(ev)
		local win = ev.data and ev.data.win
		for ns, wins in pairs(scoped) do
			if vim.tbl_contains(wins, win) then
				pcall(api.nvim__ns_set, ns, { wins = with_sticky(wins) })
			end
		end
	end,
})

--- A namespace for one pane, scoped to `wins` so marks never show in other windows
--- that display the same (real) buffer.
---@param wins integer[]
---@return integer
function M.ns_alloc(wins)
	local ns = table.remove(free_ns)
	if not ns then
		ns_count = ns_count + 1
		ns = api.nvim_create_namespace("diff_view_pane_" .. ns_count)
	end
	M.scope(ns, wins)
	return ns
end

--- Return a namespace to the pool (clears its marks in `bufs` first).
---@param ns integer
---@param bufs? integer[]
function M.ns_free(ns, bufs)
	for _, buf in ipairs(bufs or {}) do
		if api.nvim_buf_is_valid(buf) then
			pcall(api.nvim_buf_clear_namespace, buf, ns, 0, -1)
		end
	end
	scoped[ns] = nil
	pcall(api.nvim__ns_set, ns, { wins = {} })
	free_ns[#free_ns + 1] = ns
end

----------------------------------------------------------------------------------------
-- Controller
----------------------------------------------------------------------------------------

---@class DVDiffCtl
local Ctl = {}
Ctl.__index = Ctl

--- Merge an on_lines edit (first, last_old, last_new; 0-based, current buffer
--- coordinates) into the pending dirty range. Pure, exposed for tests.
--- d = { first, old_end, new_end } in document / current buffer coordinates, or nil.
function M.merge_edit(d, first, last_old, last_new)
	if not d then
		return { first, last_old, last_new }
	end
	local df, doe, dne = d[1], d[2], d[3]
	local nf = math.min(df, first)
	local pre_end = math.max(dne, last_old) -- end of the touched region, pre-edit coordinates
	local old_end
	if last_old > dne then
		old_end = math.max(doe, last_old + (doe - dne))
	else
		old_end = doe
	end
	return { nf, old_end, pre_end + (last_new - last_old) }
end

---@param o { old_lines: string[]|nil, new: { buf?: integer, lines?: string[] }|nil, opts: table, on_result: fun(res: table) }
---@return DVDiffCtl
function M.new(o)
	local engine = require("diff_view.engine")
	local self = setmetatable({
		engine = engine,
		opts = o.opts or require("diff_view.config").options,
		on_result = o.on_result,
		closed = false,
		dirty = nil,
		result = nil,
	}, Ctl)
	self.old_doc = engine.doc()
	self.old_doc:set_lines(o.old_lines or {})
	self.new_doc = engine.doc()
	local new = o.new or { lines = {} }
	if new.buf then
		self.buf = new.buf
		self.new_doc:set_lines(api.nvim_buf_get_lines(new.buf, 0, -1, false))
		self.tick = api.nvim_buf_get_changedtick(new.buf)
		local call, _, close = util.debounce(self.opts.edit_debounce_ms or 120, function()
			self:rediff()
		end)
		self.schedule, self.close_debounce = call, close
		local token = {}
		self.token = token
		api.nvim_buf_attach(new.buf, false, {
			on_lines = function(_, _, _, first, last_old, last_new)
				if self.closed or self.token ~= token then
					return true
				end
				self.dirty = M.merge_edit(self.dirty, first, last_old, last_new)
				self.schedule()
			end,
			on_reload = function()
				if self.closed or self.token ~= token then
					return true
				end
				self.dirty = "all"
				self.schedule()
			end,
			on_detach = function()
				if self.token == token then
					self.detached = true
				end
			end,
		})
	else
		self.new_doc:set_lines(new.lines or {})
	end
	self:rediff()
	return self
end

--- Apply pending edits to the new document and diff now.
function Ctl:rediff()
	if self.closed then
		return
	end
	if self.buf then
		if not api.nvim_buf_is_valid(self.buf) then
			return
		end
		local d = self.dirty
		self.dirty = nil
		if d == "all" or self.detached then
			self.new_doc:set_lines(api.nvim_buf_get_lines(self.buf, 0, -1, false))
		elseif d then
			local total = self.new_doc:line_count()
			if (d[3] - d[1]) * 2 > math.max(total, 1) then
				self.new_doc:set_lines(api.nvim_buf_get_lines(self.buf, 0, -1, false))
			else
				local lines = api.nvim_buf_get_lines(self.buf, d[1], d[3], false)
				self.new_doc:splice(d[1], d[2] - d[1], lines)
			end
		end
	end
	local ok, res = pcall(self.engine.diff, self.old_doc, self.new_doc, {
		max_cost = self.opts.max_cost,
		word_diff_max_lines = self.opts.word_diff_max_lines,
	})
	if not ok then
		util.notify("diff failed: " .. tostring(res), vim.log.levels.ERROR)
		return
	end
	self.result = res
	if self.on_result then
		self.on_result(res)
	end
end

--- Diff immediately if edits are pending (e.g. before navigating).
function Ctl:flush()
	if self.dirty and not self.closed then
		self:rediff()
	end
end

function Ctl:close()
	if self.closed then
		return
	end
	self.closed = true
	self.token = nil
	if self.close_debounce then
		self.close_debounce()
	end
	if self.old_doc then
		self.old_doc:free()
	end
	if self.new_doc then
		self.new_doc:free()
	end
	self.old_doc, self.new_doc, self.result = nil, nil, nil
end

----------------------------------------------------------------------------------------
-- Helpers shared by the views
----------------------------------------------------------------------------------------

--- Index of the last element of `arr` with key(arr[i]) <= x (0 when none).
function M.bsearch_le(arr, x, key)
	local lo, hi, idx = 1, #arr, 0
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		if key(arr[mid]) <= x then
			idx = mid
			lo = mid + 1
		else
			hi = mid - 1
		end
	end
	return idx
end

--- Index of the first element with key(arr[i]) >= x (#arr + 1 when none).
function M.bsearch_ge(arr, x, key)
	local lo, hi, idx = 1, #arr, #arr + 1
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		if key(arr[mid]) >= x then
			idx = mid
			hi = mid - 1
		else
			lo = mid + 1
		end
	end
	return idx
end

--- Connector / scroll-sync blocks from engine hunks.
function M.blocks(hunks)
	local out = {}
	for i, h in ipairs(hunks or {}) do
		local kind = h[2] == 0 and "add" or (h[4] == 0 and "delete" or "change")
		out[i] = { h[1], h[2], h[3], h[4], kind = kind }
	end
	return out
end

--- Pause / resume git-lens for a buffer, if git-lens offers it.
function M.gitlens(buf, pause)
	local ok, gl = pcall(require, "git_lens")
	if not ok or type(gl) ~= "table" then
		return
	end
	local fn = pause and gl.pause or gl.resume
	if type(fn) == "function" then
		pcall(fn, buf)
	end
end

--- Stop showing scratch buffer `buf` in `win` without closing the window (deleting a
--- buffer closes every window that shows it): the window gets an empty placeholder
--- (wiped as soon as something else is shown there), then `buf` is deleted.
---@param win integer|nil
---@param buf integer|nil
function M.release(win, buf)
	if win and buf and api.nvim_win_is_valid(win) and api.nvim_buf_is_valid(buf) and api.nvim_win_get_buf(win) == buf then
		util.set_win_buf(win, util.scratch(nil))
	end
	if buf and api.nvim_buf_is_valid(buf) then
		for _, w in ipairs(vim.fn.win_findbuf(buf)) do
			util.set_win_buf(w, util.scratch(nil))
		end
		pcall(api.nvim_buf_delete, buf, { force = true })
	end
end

--- Visible line range of a window (1-based, inclusive).
function M.visible(win)
	return vim.fn.line("w0", win), vim.fn.line("w$", win)
end

return M

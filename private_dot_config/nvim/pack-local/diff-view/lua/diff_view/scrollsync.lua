-- Synced scrolling between panes. Each instance links a left and a right window
-- through the diff blocks; the line at the middle of the scrolled window stays level
-- with its counterpart (constant offset in unchanged regions, proportional inside a
-- changed block). Horizontal scroll (leftcol) is mirrored.
--
-- One global WinScrolled handler serves every instance. A window counts as scrolled
-- by the user only when its view differs from the last view we saw or set for it, so
-- the views we set never echo back; several instances can share a window (conflict
-- three-pane view: result↔ours and result↔theirs) and a scroll propagates once along
-- the chain (breadth first, each window visited once).
local api = vim.api

local M = {}

local instances = {} ---@type table<table, true>
local known = {} ---@type table<integer, { topline: integer, leftcol: integer }>
local group

--- Start of a block on one side as a continuous line position: line n spans [n, n+1);
--- a zero-line side sits at the boundary after line `start`.
local function bstart(start, count)
	return count > 0 and start or start + 1
end

--- Map a continuous line position from one side to the other. Pure.
---@param blocks table[] { {ls, lc, rs, rc}, ... } sorted
---@param x number
---@param from_right? boolean
---@return number
function M.map(blocks, x, from_right)
	local ai, ac, bi, bc = 1, 2, 3, 4
	if from_right then
		ai, ac, bi, bc = 3, 4, 1, 2
	end
	local lo, hi, idx = 1, #blocks, 0
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		local b = blocks[mid]
		if bstart(b[ai], b[ac]) <= x then
			idx = mid
			lo = mid + 1
		else
			hi = mid - 1
		end
	end
	if idx == 0 then
		return x
	end
	local b = blocks[idx]
	local as, an = bstart(b[ai], b[ac]), b[ac]
	local bs, bn = bstart(b[bi], b[bc]), b[bc]
	if x < as + an then
		return bs + (x - as) * bn / an
	end
	return x + (bs + bn) - (as + an)
end

--- Map a line number (1-based) to the other side, clamped to [1, max_line].
function M.map_line(blocks, lnum, from_right, max_line)
	local y = math.floor(M.map(blocks, lnum + 0.5, from_right))
	return math.max(1, math.min(y, math.max(1, max_line or y)))
end

local function view(win)
	return api.nvim_win_call(win, vim.fn.winsaveview)
end

----------------------------------------------------------------------------------------
-- Wrapping panes (soft-wrapped prose): positions in screen rows. Each walk measures at
-- most a window height of lines (nvim_win_text_height, one line per call).
----------------------------------------------------------------------------------------

local function line_rows(win, l)
	return math.max(1, api.nvim_win_text_height(win, { start_row = l - 1, end_row = l - 1 }).all)
end

--- Rows of the topline scrolled out of view ('skipcol' of a line longer than the window).
local function skipped_rows(win, v)
	if (v.skipcol or 0) <= 0 then
		return 0
	end
	local info = vim.fn.getwininfo(win)[1]
	local w = info and (info.width - info.textoff) or 0
	return w > 0 and math.floor(v.skipcol / w) or 0
end

--- Continuous line position `rows` screen rows below the top of a wrapping window
--- (line n spans [n, n+1) over its rows; past the last line one row a line).
local function line_at_rows(win, v, rows, count)
	local acc = -skipped_rows(win, v)
	local l = v.topline
	while l <= count do
		local h = line_rows(win, l)
		if acc + h > rows then
			return l + (rows - acc) / h
		end
		acc = acc + h
		l = l + 1
	end
	return l + (rows - acc)
end

--- Topline of a wrapping window that puts continuous line position `x` `rows` screen
--- rows below its top (nearest whole line), within [1, count].
local function top_for(win, x, rows, count)
	local l = math.max(1, math.min(math.floor(x), count + 1))
	local into = x - l
	if l <= count then
		into = into * line_rows(win, l)
	end
	local need, acc = rows - into, 0
	while l > 1 do
		local h = line_rows(win, l - 1)
		if need - acc <= h / 2 then
			break
		end
		acc = acc + h
		l = l - 1
	end
	return math.max(1, math.min(l, count))
end

--- Lines a cursor may be on in a wrapping window with topline `top` without Neovim
--- scrolling to it: 'scrolloff' screen rows from either edge.
local function cursor_range(win, top, height, so, count)
	local lo, acc = top, 0
	if top > 1 then
		while acc < so and lo < count do
			acc = acc + line_rows(win, lo)
			lo = lo + 1
		end
	end
	local hi
	hi, acc = top, 0
	while hi <= count do
		local h = line_rows(win, hi)
		if acc + h > height - so then
			break
		end
		acc = acc + h
		hi = hi + 1
	end
	return lo, math.max(top, hi - 1)
end

local function remember(win)
	local v = view(win)
	known[win] = { topline = v.topline, leftcol = v.leftcol }
	return v
end

---@class DVScrollSync
local S = {}
S.__index = S

--- Align `dst` to `src` (one of this instance's windows).
function S:_apply(src, dst)
	if not (api.nvim_win_is_valid(src) and api.nvim_win_is_valid(dst)) then
		return
	end
	local from_right = src == self.right_win
	local sv = view(src)
	local hs = api.nvim_win_get_height(src)
	local hd = api.nvim_win_get_height(dst)
	local dbuf = api.nvim_win_get_buf(dst)
	local count = api.nvim_buf_line_count(dbuf)
	local swrap, dwrap = vim.wo[src].wrap, vim.wo[dst].wrap
	local mid
	if swrap then
		mid = line_at_rows(src, sv, hs / 2, api.nvim_buf_line_count(api.nvim_win_get_buf(src)))
	else
		mid = sv.topline + hs / 2
	end
	local m2 = M.map(self.blocks, mid, from_right)
	local top
	if dwrap then
		top = top_for(dst, m2, hd / 2, count)
	else
		top = math.floor(m2 - hd / 2 + 0.5)
		top = math.max(1, math.min(top, count))
	end
	local dv = view(dst)
	local new = { topline = top, leftcol = sv.leftcol }
	-- keep the destination cursor inside the new view (respecting 'scrolloff'),
	-- otherwise Neovim would scroll back to it
	local so = vim.wo[dst].scrolloff
	if so < 0 then
		so = vim.o.scrolloff
	end
	so = math.min(so, math.floor((hd - 1) / 2))
	local lo, hi
	if dwrap then
		lo, hi = cursor_range(dst, top, hd, so, count)
	else
		lo = top + (top > 1 and so or 0)
		hi = math.min(count, top + hd - 1 - so)
	end
	if hi < lo then
		hi = lo
	end
	if dv.lnum < lo then
		new.lnum = math.min(lo, count)
	elseif dv.lnum > hi then
		new.lnum = math.max(1, hi)
	end
	if dv.topline ~= new.topline or dv.leftcol ~= new.leftcol or new.lnum then
		api.nvim_win_call(dst, function()
			vim.fn.winrestview(new)
		end)
	end
	remember(dst)
end

--- Propagate a scroll of `win` to every linked window (breadth first).
local function propagate(win)
	local visited = { [win] = true }
	local queue = { win }
	local i = 1
	while i <= #queue do
		local w = queue[i]
		i = i + 1
		for inst in pairs(instances) do
			local other
			if inst.left_win == w then
				other = inst.right_win
			elseif inst.right_win == w then
				other = inst.left_win
			end
			if other and not visited[other] and api.nvim_win_is_valid(other) then
				visited[other] = true
				inst:_apply(w, other)
				queue[#queue + 1] = other
			end
		end
	end
end

local function participating(win)
	for inst in pairs(instances) do
		if inst.left_win == win or inst.right_win == win then
			return true
		end
	end
	return false
end

--- WinScrolled handler (exposed for tests: pass the list of scrolled windows).
---@param wins? integer[]
function M._on_scrolled(wins)
	if not wins then
		wins = {}
		for k in pairs(vim.v.event) do
			local w = tonumber(k)
			if w then
				wins[#wins + 1] = w
			end
		end
	end
	for _, w in ipairs(wins) do
		if participating(w) and api.nvim_win_is_valid(w) then
			local v = view(w)
			local kn = known[w]
			if not kn or kn.topline ~= v.topline or kn.leftcol ~= v.leftcol then
				known[w] = { topline = v.topline, leftcol = v.leftcol }
				propagate(w)
			end
		end
	end
end

--- Inside a WinScrolled handler: apply the synced scrolls for this event now
--- (idempotent; the module's own handler then finds nothing left to do). Listeners
--- that draw from both panes (connector gutters) call it first, so they draw the
--- final layout once instead of a half-synced one and then the final one.
function M.settle()
	if group then
		M._on_scrolled()
	end
end

local function ensure_autocmd()
	if group then
		return
	end
	group = api.nvim_create_augroup("diff_view_scrollsync", { clear = true })
	api.nvim_create_autocmd("WinScrolled", {
		group = group,
		callback = function()
			M._on_scrolled()
		end,
	})
end

---@param o { left_win: integer, right_win: integer, blocks?: table[] }
---@return DVScrollSync
function M.new(o)
	local self = setmetatable({ left_win = o.left_win, right_win = o.right_win, blocks = o.blocks or {} }, S)
	instances[self] = true
	ensure_autocmd()
	if api.nvim_win_is_valid(self.left_win) then
		remember(self.left_win)
	end
	if api.nvim_win_is_valid(self.right_win) then
		remember(self.right_win)
	end
	return self
end

function S:set_blocks(blocks)
	self.blocks = blocks or {}
end

--- Map a line of this instance's left (from_right=false) or right side to the other.
function S:map_line(lnum, from_right)
	local dst = from_right and self.left_win or self.right_win
	local max = api.nvim_win_is_valid(dst) and api.nvim_buf_line_count(api.nvim_win_get_buf(dst)) or nil
	return M.map_line(self.blocks, lnum, from_right, max)
end

M._line_at_rows, M._top_for = line_at_rows, top_for

--- Align every linked window to `win` now (e.g. after opening or navigating).
function S:sync_from(win)
	if not api.nvim_win_is_valid(win) then
		return
	end
	remember(win)
	propagate(win)
end

function S:close()
	instances[self] = nil
	for _, w in ipairs({ self.left_win, self.right_win }) do
		if not participating(w) then
			known[w] = nil
		end
	end
	if next(instances) == nil and group then
		pcall(api.nvim_del_augroup_by_id, group)
		group = nil
	end
end

M._instances = instances

return M

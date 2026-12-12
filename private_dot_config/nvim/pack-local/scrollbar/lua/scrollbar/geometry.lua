-- Where things sit on the bar (specs/geometry.md). Everything is measured in screen
-- rows of the window's text, as Neovim draws it: closed folds count one row, wrapped
-- lines several, virtual lines (git-lens blame, diff filler) theirs. Neovim counts
-- them (nvim_win_text_height, C); this module only decides what to ask.
--
-- One pass over the buffer (on layout changes) gives the total and checkpoints: the
-- rows before every STEP-th line. Any other line is then counted from the checkpoint
-- before it, so a jump, a mark or the view's top never costs more than STEP lines.
local api = vim.api

local M = {}

M.STEP = 256

local function height(win, from, to)
	-- rows of lines from..to (1-based, inclusive), virtual lines above each included
	if to < from then
		return 0
	end
	return api.nvim_win_text_height(win, { start_row = from - 1, end_row = to - 1 }).all
end

--- Rows before line `lnum` (1-based), counted from the start. O(lnum).
function M.rows_before(win, lnum)
	return height(win, 1, lnum - 1)
end

--- Screen rows between the tops of lines `a` and `b` (negative when b is above a).
function M.between(win, a, b)
	if a == b then
		return 0
	elseif b > a then
		return height(win, a, b - 1)
	end
	return -height(win, b, a - 1)
end

--- One pass: checkpoints (cps[k] = rows before line k * STEP + 1), the total rows
--- (virtual lines below the last line included) and the rows before each of `lines`
--- (sorted, 1-based; past the end counts as n + 1), all in one walk down the buffer.
---@param lines? integer[]
---@return integer[] cps, integer total, table<integer, integer> pos
function M.measure(win, n, lines)
	local step = M.STEP
	local want, seen = {}, {}
	local function add(l)
		if not seen[l] then
			seen[l] = true
			want[#want + 1] = l
		end
	end
	for l = step + 1, n + 1, step do
		add(l)
	end
	for _, l in ipairs(lines or {}) do
		add(math.min(l, n + 1))
	end
	add(n + 1)
	table.sort(want)
	local at = { [1] = 0 }
	local acc, prev = 0, 1
	for _, l in ipairs(want) do
		if l > prev then
			acc = acc + height(win, prev, l - 1)
			prev = l
		end
		at[l] = acc
	end
	local cps = { [0] = 0 }
	for k = 1, math.floor(n / step) do
		cps[k] = at[k * step + 1]
	end
	local pos = {}
	for _, l in ipairs(lines or {}) do
		pos[l] = at[math.min(l, n + 1)]
	end
	-- virtual lines below the last line count only when end_row is omitted
	local tail = n > 0 and api.nvim_win_text_height(win, { start_row = n - 1 }).all - height(win, n, n) or 0
	return cps, at[n + 1] + tail, pos
end

--- Rows before line `lnum` from the nearest checkpoint (at most STEP lines counted).
function M.from_checkpoint(win, cps, lnum)
	local k = math.floor((lnum - 1) / M.STEP)
	while k > 0 and not cps[k] do
		k = k - 1
	end
	local base = k * M.STEP + 1
	return (cps[k] or 0) + height(win, base, lnum - 1)
end

--- Rows before each of `lines` (sorted, distinct, 1-based; clamped to n + 1):
--- { [lnum] = rows }. Walks the marks in order, jumping to a checkpoint whenever it
--- is nearer than the previous mark, so the cost is about min(n, marks * STEP) lines.
---@param lines integer[]
function M.positions(win, lines, cps, n)
	local out = {}
	local step = M.STEP
	local prev, acc = 1, 0
	for _, l in ipairs(lines) do
		local to = math.min(l, n + 1)
		local k = math.floor((to - 1) / step)
		local base = k * step + 1
		if cps[k] and base > prev then
			prev, acc = base, cps[k]
		end
		if to > prev then
			acc = acc + height(win, prev, to - 1)
			prev = to
		end
		out[l] = acc
	end
	return out
end

--- Rows hidden above the top line's text: its virtual lines / diff filler not shown
--- (topfill) and, with 'smoothscroll', the rows of the line scrolled off (skipcol).
---@param view table winsaveview()
function M.top_extra(win, view, textwidth)
	local fill = api.nvim_win_text_height(win, { start_row = view.topline - 1, end_row = view.topline - 1, end_vcol = 0 }).all
	local extra = math.max(0, fill - (view.topfill or 0))
	if (view.skipcol or 0) > 0 and textwidth > 0 then
		extra = extra + math.floor(view.skipcol / textwidth)
	end
	return extra
end

--- VS Code's scroll height in rows (viewLayout.ts, 'scrollBeyondLastLine' on): the
--- text plus a view less one row, since the last line can scroll up to the top.
function M.scroll_rows(total, height)
	return math.max(height, total + math.max(0, height - 1))
end

local function round(x)
	return math.floor(x + 0.5) -- JavaScript's Math.round
end

--- VS Code's slider (scrollbarState.ts), in one unit (CSS pixels, half rows, ...):
--- `visible` the view's height, `scroll` the scroll height, `pos` the scroll position,
--- `min` the smallest slider. Returns its top and size; nil when it is not needed
--- (nothing to scroll).
function M.slider(visible, scroll, pos, min)
	visible, scroll, pos = round(visible), round(scroll), round(pos)
	if not (scroll > 0 and scroll > visible) then
		return nil
	end
	local size = round(math.max(min, math.floor(visible * visible / scroll)))
	size = math.min(size, visible)
	local ratio = (visible - size) / (scroll - visible)
	pos = math.min(math.max(pos, 0), scroll - visible)
	return round(pos * ratio), size
end

return M

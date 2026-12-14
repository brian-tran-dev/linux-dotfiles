-- Which lines stick (specs/behavior.md "Which lines stick"): VS Code's
-- getCandidateStickyLinesIntersecting (stickyScrollProvider.ts) and
-- findScrollWidgetState (stickyScrollController.ts), in screen rows instead of pixels.
-- Pure: rows are given as functions.
local M = {}

-- Index of the last child starting at or before `line`, else 1 (VS Code's
-- binarySearch followed by updateIndex).
local function last_at_or_before(c, line)
	local lo, hi, idx = 1, #c, 1
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		if c[mid].s <= line then
			idx = mid
			lo = mid + 1
		else
			hi = mid - 1
		end
	end
	return idx
end

--- Scopes around the lines `first`..`last` in view, depth first: { s, e, d, k } where
--- `e` is the line before the element's end (its closing line), `d` the slot and `k`
--- the element's kind.
---@param root table element tree (model.lua)
---@param nlines integer lines in the buffer
function M.candidates(root, first, last, nlines)
	local out = {}
	local function walk(node, depth, last_start)
		local c = node.c
		if not c or not c[1] then
			return
		end
		local prev = last_start
		for i = last_at_or_before(c, first), last_at_or_before(c, last) do
			local ch = c[i]
			local s, e = ch.s, ch.e
			-- at least three lines, touching the view, not on its parent's line, inside
			-- the buffer (one past the end allowed: indentation regions ending at it)
			if e and e > s + 1 and first <= e + 1 and s - 1 <= last and s ~= prev and s >= 1 and e <= nlines + 1 then
				prev = s
				out[#out + 1] = { s = s, e = e - 1, d = depth, k = ch.k }
				walk(ch, depth + 1, s)
			end
		end
	end
	walk(root, 0, -1)
	return out
end

--- The sticky lines: a scope takes slot `d` (screen row `d` under the window's top)
--- when its first line is above that row and its last line reaches below it. A scope
--- ending at the slot slides away under the next line (VS Code's push, in whole rows).
---@param top_of fun(line: integer): integer screen row of the line's first row (< 0 above the view)
---@param bottom_of fun(line: integer): integer screen row just below the line's last row
---@param max integer
---@return integer[] lines, integer[] ends each scope's last line before its end, (string|false)[] kinds
function M.pick(cands, top_of, bottom_of, max)
	local lines, ends, kinds = {}, {}, {}
	if max < 1 then
		return lines, ends, kinds
	end
	for _, c in ipairs(cands) do
		local d = c.d
		if d == #lines and d > top_of(c.s) and d < bottom_of(c.e) then
			lines[#lines + 1] = c.s
			ends[#ends + 1] = c.e
			kinds[#kinds + 1] = c.k or false
			if #lines == max then
				break
			end
		end
	end
	return lines, ends, kinds
end

return M

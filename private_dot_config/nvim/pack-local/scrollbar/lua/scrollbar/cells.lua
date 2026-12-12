-- Block-character renderer (specs/rendering.md "Block characters"): one cell per bar
-- row. The thumb fills the right half of a cell, to half a row ("▐", "▝" upper, "▗"
-- lower); a mark fills the left half ("▌"), the most important kind winning a row. A
-- mark beside the thumb keeps the thumb's colour behind it (one cell, two colours).
-- Rows with neither stay blank: the float lets the text under them show.
local M = {}

-- left-half priority: the first kind in this list wins a row
M.PRIORITY = { "error", "warn", "search", "delete", "change", "add", "info", "hint", "cursor" }
local rank = {}
for i, k in ipairs(M.PRIORITY) do
	rank[k] = i
end
M.rank = rank

local THUMB = { [0] = " ", "▝", "▗", "▐" } -- bit 1 upper half, bit 2 lower half

--- Cells for a bar of `rows` rows. `thumb` = { top, bottom } in rows (fractions),
--- `marks` = { { top, bottom, kind } } in rows. Returns { { text, kind|nil, on_thumb } }
--- per row (1-based).
function M.layout(rows, thumb, marks)
	local halves = {}
	if thumb then
		local t2 = math.floor(thumb[1] * 2 + 0.5)
		local b2 = math.max(math.floor(thumb[2] * 2 + 0.5), t2 + 1)
		for h = math.max(t2, 0), math.min(b2, rows * 2) - 1 do
			local r = math.floor(h / 2)
			halves[r] = (halves[r] or 0) + (h % 2 == 0 and 1 or 2)
		end
	end
	local left = {}
	for _, m in ipairs(marks) do
		local r0 = math.floor(m[1])
		local r1 = math.max(r0, math.ceil(m[2]) - 1)
		local k = rank[m[3]] or #M.PRIORITY
		for r = math.max(r0, 0), math.min(r1, rows - 1) do
			if not left[r] or k < left[r] then
				left[r] = k
			end
		end
	end
	local out = {}
	for r = 0, rows - 1 do
		local th, k = halves[r] or 0, left[r]
		if k then
			out[r + 1] = { "▌", M.PRIORITY[k], th > 0 }
		else
			out[r + 1] = { THUMB[th], nil, th > 0 }
		end
	end
	return out
end

return M

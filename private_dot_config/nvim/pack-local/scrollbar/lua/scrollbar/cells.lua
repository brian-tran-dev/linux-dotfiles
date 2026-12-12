-- Block-character renderer (specs/rendering.md "Block characters"): one cell per bar
-- row, the same picture as the image in coarser steps. Every cell has the track's
-- colour behind it; the thumb fills whole cells, to half a row ("█", "▀" upper half,
-- "▄" lower half). A mark is a thin tick on the cell's edge — git changes on the left
-- ("▏"), diagnostics and search matches on the right ("▕") — with the track or thumb
-- colour behind it; the most important mark wins a row. The cursor is a line across
-- the thumb ("━") on a row with no other mark.
local M = {}

-- the first kind in this list wins a row
M.PRIORITY = { "error", "warn", "search", "delete", "change", "add", "info", "hint", "cursor" }
local rank = {}
for i, k in ipairs(M.PRIORITY) do
	rank[k] = i
end
M.rank = rank

local LEFT = { add = true, change = true, delete = true }
local THUMB = { [0] = " ", "▀", "▄", "█" } -- bit 1 upper half, bit 2 lower half

--- Cells for a bar of `rows` rows. `thumb` = { top, bottom } in rows (fractions),
--- `marks` = { { top, bottom, kind } } in rows. Returns per row (1-based)
--- { text, kind, on_thumb } where kind is a mark kind, "thumb" or "track".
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
	local best = {}
	for _, m in ipairs(marks) do
		local r0 = math.floor(m[1])
		local r1 = math.max(r0, math.ceil(m[2]) - 1)
		local k = rank[m[3]] or #M.PRIORITY
		for r = math.max(r0, 0), math.min(r1, rows - 1) do
			if not best[r] or k < best[r] then
				best[r] = k
			end
		end
	end
	local out = {}
	for r = 0, rows - 1 do
		local th, k = halves[r] or 0, best[r]
		local kind = k and M.PRIORITY[k]
		if kind == "cursor" then
			out[r + 1] = { "━", "cursor", th > 0 }
		elseif kind then
			out[r + 1] = { LEFT[kind] and "▏" or "▕", kind, th > 0 }
		elseif th > 0 then
			out[r + 1] = { THUMB[th], "thumb", true }
		else
			out[r + 1] = { " ", "track", false }
		end
	end
	return out
end

return M

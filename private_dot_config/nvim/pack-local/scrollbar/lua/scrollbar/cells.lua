-- Block-character renderer (specs/rendering.md "Block characters"): VS Code's look in
-- whole cells, one per bar row. A terminal cell has no transparency, so the colours
-- are mixed here the way VS Code paints them: marks over the background, the slider
-- over both.
--   plain row        "▏" the border line, on the background
--   slider row       "▏" on the slider's colour; "▀" / "▄" where it ends mid-row
--   mark row         by lane: "▍" git changes (left), "┃" search matches (centre),
--                    "▋" in reverse for diagnostics (right); the one VS Code paints
--                    last wins the row
--   cursor row       "━" across (a row with no mark)
local hl = require("scrollbar.highlights")
local image = require("scrollbar.image")

local M = {}

--- Cells for a bar of `rows` rows. `slider` = { top, bottom } in half rows (or nil),
--- `marks` = { { top, bottom, kind } } in bar rows, `cursor` = a bar row (or nil),
--- `pal` = highlights.palette. Returns per row (1-based) { text, fg, bg, kind }.
function M.layout(rows, slider, marks, cursor, pal)
	local order = image.order(pal)
	local rank = {}
	for i, k in ipairs(order) do
		rank[k] = i
	end
	local best = {}
	for _, m in ipairs(marks) do
		local k = rank[m[3]]
		if k then
			local r0 = math.floor(m[1])
			local r1 = math.max(r0, math.ceil(m[2]) - 1)
			for r = math.max(r0, 0), math.min(r1, rows - 1) do
				if not best[r] or k > best[r] then
					best[r] = k
				end
			end
		end
	end
	local over = hl.over
	local base, bg, sl = pal.base, pal.background, pal.thumb
	local slider_bg = over(sl, base)
	local border = over(pal.border, base, 0.5)
	local border_on_slider = over(sl, border)
	local cur = cursor and math.floor(cursor)
	local out = {}
	for r = 0, rows - 1 do
		local up = slider ~= nil and slider[1] <= 2 * r and 2 * r < slider[2]
		local lo = slider ~= nil and slider[1] <= 2 * r + 1 and 2 * r + 1 < slider[2]
		local on = up or lo
		local under = on and slider_bg or bg
		local k = best[r]
		if k then
			local kind = order[k]
			local c = over(pal[kind], base)
			if on then
				c = over(sl, c)
			end
			local lane = image.LANE[kind]
			if lane == "right" then
				out[r + 1] = { "▋", under or base, c, kind }
			else
				out[r + 1] = { lane == "left" and "▍" or "┃", c, under, kind }
			end
		elseif cur == r and pal.cursor then
			local c = over(pal.cursor, base)
			if on then
				c = over(sl, c)
			end
			out[r + 1] = { "━", c, under, "cursor" }
		elseif up and lo then
			out[r + 1] = { "▏", border_on_slider, slider_bg, "thumb" }
		elseif on then
			out[r + 1] = { up and "▀" or "▄", slider_bg, bg, "thumb" }
		else
			out[r + 1] = { "▏", border, bg, "ruler" }
		end
	end
	return out
end

return M

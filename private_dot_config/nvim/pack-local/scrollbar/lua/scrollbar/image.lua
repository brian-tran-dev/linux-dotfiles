-- Image raster for the Kitty renderer (specs/rendering.md "Images"): one RGBA image
-- the size of the bar in pixels. Three lanes across the cell: git changes on the left,
-- diagnostics and search matches in the middle, a thin rounded thumb on the right; the
-- cursor is a short line across all three. Marks sit at their exact pixel rows (at
-- least a few pixels tall); the thumb's ends are anti-aliased.
local M = {}

local ffi_ok, ffi = pcall(require, "ffi")

local MID_ORDER = { "hint", "info", "search", "warn", "error" } -- drawn in order: last wins
local GIT = { add = true, change = true, delete = true }

--- Lane edges in pixels for a cell `w` pixels wide.
function M.lanes(w)
	local gw = math.max(2, math.floor(w * 0.22 + 0.5))
	local mw = math.max(2, math.floor(w * 0.3 + 0.5))
	local mid0 = gw + 1
	local mid1 = math.min(mid0 + mw, w)
	local tw = math.max(2, math.floor(w * 0.32 + 0.5))
	local t1 = math.max(w - 1, mid1 + 1)
	local t0 = math.max(t1 - tw, mid1)
	t1 = math.min(t1, w)
	return { git = { 0, gw }, mid = { mid0, mid1 }, thumb = { t0, t1 } }
end

--- RGBA pixels (string) for `s` = { w, h, ch, thumb = { top, bottom } (pixels,
--- fractions), marks = { { top, bottom, kind } } (pixels), cursor = y (pixels),
--- palette = { kind = { r, g, b, a } } }, and the cell rows (0-based) that hold
--- anything, as a set.
function M.raster(s)
	assert(ffi_ok, "LuaJIT ffi needed for images")
	local w, h = s.w, s.h
	local stride = w * 4
	local px = ffi.new("uint8_t[?]", w * h * 4)
	local used = {}
	local pal = s.palette

	local function rect(x0, x1, y0, y1, c)
		y0, y1 = math.max(0, y0), math.min(h, y1)
		x0, x1 = math.max(0, x0), math.min(w, x1)
		if y1 <= y0 or x1 <= x0 or not c then
			return
		end
		local r, g, b, a = c[1], c[2], c[3], c[4] or 255
		for y = y0, y1 - 1 do
			local i = y * stride + x0 * 4
			for _ = x0, x1 - 1 do
				px[i], px[i + 1], px[i + 2], px[i + 3] = r, g, b, a
				i = i + 4
			end
			used[y] = true
		end
	end

	local min_mark = math.max(2, math.floor(s.ch / 7 + 0.5))
	--- pixel rows of a mark: its exact span, at least min_mark, kept inside the image
	local function span(top, bottom, min)
		local y0 = math.floor(top)
		local y1 = math.max(math.ceil(bottom), y0 + min)
		if y1 > h then
			y0, y1 = math.max(0, h - min), h
		end
		return y0, y1
	end

	local lanes = M.lanes(w)

	-- thumb: a rounded bar (signed distance to a capsule), anti-aliased
	if s.thumb and pal.thumb then
		local t0, t1 = lanes.thumb[1], lanes.thumb[2]
		local top, bottom = s.thumb[1], math.max(s.thumb[2], s.thumb[1] + (t1 - t0))
		local cx, cy = (t0 + t1) / 2, (top + bottom) / 2
		local r = (t1 - t0) / 2
		local hy = math.max((bottom - top) / 2 - r, 0)
		local c = pal.thumb
		local alpha = c[4] or 255
		for y = math.max(0, math.floor(top)), math.min(h, math.ceil(bottom)) - 1 do
			local qy = math.abs(y + 0.5 - cy) - hy
			local i = y * stride + t0 * 4
			for x = t0, t1 - 1 do
				local qx = math.abs(x + 0.5 - cx)
				local d
				if qy > 0 then
					d = math.sqrt(qx * qx + qy * qy) - r
				else
					d = qx - r
				end
				local cov = math.min(math.max(0.5 - d, 0), 1)
				if cov > 0 then
					px[i], px[i + 1], px[i + 2], px[i + 3] = c[1], c[2], c[3], math.floor(alpha * cov + 0.5)
					used[y] = true
				end
				i = i + 4
			end
		end
	end

	-- git lane
	for _, m in ipairs(s.marks) do
		if GIT[m[3]] then
			local y0, y1 = span(m[1], m[2], min_mark)
			rect(lanes.git[1], lanes.git[2], y0, y1, pal[m[3]])
		end
	end
	-- middle lane, the most important kind drawn last
	for _, kind in ipairs(MID_ORDER) do
		for _, m in ipairs(s.marks) do
			if m[3] == kind then
				local y0, y1 = span(m[1], m[2], min_mark)
				rect(lanes.mid[1], lanes.mid[2], y0, y1, pal[kind])
			end
		end
	end
	-- cursor: across the lanes
	if s.cursor and pal.cursor then
		local y0, y1 = span(s.cursor, s.cursor, math.max(2, math.floor(s.ch / 10 + 0.5)))
		rect(0, w, y0, y1, pal.cursor)
	end

	local rows = {}
	for y in pairs(used) do
		rows[math.floor(y / s.ch)] = true
	end
	return ffi.string(px, w * h * 4), rows
end

M.available = ffi_ok

return M

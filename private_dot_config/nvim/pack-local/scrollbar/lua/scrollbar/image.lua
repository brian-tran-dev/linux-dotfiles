-- Image raster for the Kitty renderer (specs/rendering.md "Images"): one RGBA image
-- the size of the bar in pixels. A rounded track from top to bottom, the thumb as a
-- rounded bar inside it, and the marks as small ticks along the track's edges, beside
-- the thumb: git changes on the left edge, diagnostics and search matches on the
-- right. The cursor is a short line across the thumb. Marks sit at their exact pixel
-- rows (at least a few pixels tall); every edge is anti-aliased.
local M = {}

local ffi_ok, ffi = pcall(require, "ffi")

local RIGHT_ORDER = { "hint", "info", "search", "warn", "error" } -- drawn in order: last wins
local GIT = { add = true, change = true, delete = true }

--- Horizontal layout in pixels for a cell `w` pixels wide: the track, the thumb inside
--- it, and the two tick lanes between the track's edges and the thumb.
function M.lanes(w)
	local pad = math.max(1, math.floor(w * 0.14 + 0.5))
	local track = { pad, w - pad }
	local tw = track[2] - track[1]
	local gap = math.max(1, math.floor(tw * 0.2 + 0.5))
	if tw - 2 * gap < 2 then
		gap = math.max(0, math.floor((tw - 2) / 2))
	end
	return {
		track = track,
		thumb = { track[1] + gap, track[2] - gap },
		left = { track[1], track[1] + math.max(gap, 1) },
		right = { track[2] - math.max(gap, 1), track[2] },
	}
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
	local pal = s.palette
	local lanes = M.lanes(w)

	--- paint colour c over pixel (x, y) with coverage cov (0..1), alpha-blended
	local function over(x, y, c, cov)
		local a = (c[4] or 255) / 255 * cov
		if a <= 0 then
			return
		end
		local i = y * stride + x * 4
		if a >= 1 or px[i + 3] == 0 then -- covers it, or nothing below: plain write
			px[i], px[i + 1], px[i + 2], px[i + 3] = c[1], c[2], c[3], math.floor(a * 255 + 0.5)
			return
		end
		local da = px[i + 3] / 255
		local oa = a + da * (1 - a)
		if oa <= 0 then
			return
		end
		for k = 0, 2 do
			px[i + k] = math.floor((c[k + 1] * a + px[i + k] * da * (1 - a)) / oa + 0.5)
		end
		px[i + 3] = math.floor(oa * 255 + 0.5)
	end

	--- a vertical capsule over x0..x1, y top..bottom (fractions), anti-aliased. Rows of
	--- its straight middle are all alike: the first one is painted, the others copied
	--- (only inside rows `same0..same1`, where what lies below is alike too).
	local function capsule(x0, x1, top, bottom, c, same0, same1)
		if not c or x1 <= x0 or bottom <= top then
			return
		end
		local r = (x1 - x0) / 2
		local cx, cy = (x0 + x1) / 2, (top + bottom) / 2
		local hy = math.max((bottom - top) / 2 - r, 0)
		local seg, bytes = nil, (x1 - x0) * 4
		for y = math.max(0, math.floor(top)), math.min(h, math.ceil(bottom)) - 1 do
			local qy = math.abs(y + 0.5 - cy) - hy
			local body = qy <= -0.5 and y >= same0 and y < same1
			if body and seg then
				ffi.copy(px + y * stride + x0 * 4, seg, bytes)
			else
				for x = x0, x1 - 1 do
					local qx = math.abs(x + 0.5 - cx)
					local d = qy > 0 and math.sqrt(qx * qx + qy * qy) - r or qx - r
					local cov = math.min(math.max(0.5 - d, 0), 1)
					if cov > 0 then
						over(x, y, c, cov)
					end
				end
				if body then
					seg = ffi.new("uint8_t[?]", bytes)
					ffi.copy(seg, px + y * stride + x0 * 4, bytes)
				end
			end
		end
	end

	--- a rectangle over x0..x1, y top..bottom (fractions: partial rows blend)
	local function rect(x0, x1, top, bottom, c)
		if not c then
			return
		end
		for y = math.max(0, math.floor(top)), math.min(h, math.ceil(bottom)) - 1 do
			local cov = math.min(bottom, y + 1) - math.max(top, y)
			if cov > 0 then
				for x = math.max(0, x0), math.min(w, x1) - 1 do
					over(x, y, c, cov)
				end
			end
		end
	end

	local min_mark = math.max(2, s.ch / 6)
	--- a mark's rows: its exact span, at least min_mark tall, kept inside the image
	local function span(top, bottom)
		if bottom - top < min_mark then
			local mid = (top + bottom) / 2
			top, bottom = mid - min_mark / 2, mid + min_mark / 2
		end
		if top < 0 then
			top, bottom = 0, bottom - top
		end
		if bottom > h then
			top, bottom = top - (bottom - h), h
		end
		return top, bottom
	end

	-- track: full height
	local tr = (lanes.track[2] - lanes.track[1]) / 2
	capsule(lanes.track[1], lanes.track[2], 0, h, pal.track, 0, h)
	-- thumb: at least as tall as it is wide, so it stays a rounded bar
	if s.thumb then
		local t0, t1 = lanes.thumb[1], lanes.thumb[2]
		local top, bottom = s.thumb[1], s.thumb[2]
		local min = t1 - t0
		if bottom - top < min then
			local mid = (top + bottom) / 2
			top, bottom = math.max(0, mid - min / 2), math.min(h, mid + min / 2)
		end
		-- below its middle lies the track's straight part (not its rounded ends)
		capsule(t0, t1, top, bottom, pal.thumb, math.ceil(tr) + 1, h - math.ceil(tr) - 1)
	end
	-- ticks along the edges, beside the thumb
	for _, m in ipairs(s.marks) do
		if GIT[m[3]] then
			local t, b = span(m[1], m[2])
			rect(lanes.left[1], lanes.left[2], t, b, pal[m[3]])
		end
	end
	for _, kind in ipairs(RIGHT_ORDER) do
		for _, m in ipairs(s.marks) do
			if m[3] == kind then
				local t, b = span(m[1], m[2])
				rect(lanes.right[1], lanes.right[2], t, b, pal[kind])
			end
		end
	end
	-- cursor: a short line across the thumb
	if s.cursor and pal.cursor then
		local t, b = span(s.cursor, s.cursor)
		local lh = math.max(2, s.ch / 16)
		local mid = (t + b) / 2
		rect(lanes.thumb[1], lanes.thumb[2], mid - lh / 2, mid + lh / 2, pal.cursor)
	end

	-- every row holds the track
	local rows = {}
	for r = 0, math.ceil(h / s.ch) - 1 do
		rows[r] = true
	end
	return ffi.string(px, w * h * 4), rows
end

M.available = ffi_ok

return M

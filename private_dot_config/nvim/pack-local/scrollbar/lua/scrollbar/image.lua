-- Image raster for the Kitty renderer (specs/rendering.md "Images"): VS Code's
-- overview ruler with its scrollbar slider on top, pixel for pixel, as one RGBA image
-- the size of the bar. The bar's cell is VS Code's 14-pixel-wide scrollbar, so one
-- VS Code (CSS) pixel is cell width / 14 image pixels.
--
-- Paint order, as decorationsOverviewRuler.ts and then the slider above it:
--   1. the editor's background;
--   2. the marks, kind by kind in VS Code's order (z-index, then colour), each in its
--      lane: git changes left, search matches in the centre, diagnostics right;
--   3. the cursor: a 2-pixel line across all lanes, centred on its line's top;
--   4. the border: a 1-pixel line stroked along the left and top edges (half of it
--      falls outside the canvas, so it shows at half strength);
--   5. the slider over the whole width.
local M = {}

local ffi_ok, ffi = pcall(require, "ffi")
if ffi_ok then
	pcall(ffi.cdef, "int memcmp(const void *a, const void *b, size_t n);")
end

M.SCROLLBAR_PX = 14 -- editor.scrollbar.verticalScrollbarSize
M.MIN_SLIDER_PX = 20 -- scrollbarState.ts MINIMUM_SLIDER_SIZE
M.MIN_MARK_PX = 6 -- decorationsOverviewRuler.ts MIN_DECORATION_HEIGHT
M.CURSOR_PX = 2

local buffer, buffer_size

-- lane and z-index per kind (quickDiffDecorator.ts, findDecorations.ts,
-- markerDecorationsService.ts); hints have no colour in VS Code's ruler
M.LANE = {
	add = "left",
	change = "left",
	delete = "left",
	search = "center",
	info = "right",
	warn = "right",
	error = "right",
}
M.ZINDEX = { add = 0, change = 0, delete = 0, info = 10, search = 10, warn = 20, error = 30 }

--- VS Code's Color.toString: how it breaks paint-order ties between equal z-indexes
local function css(c)
	if c[4] >= 1 then
		return ("#%02x%02x%02x"):format(c[1], c[2], c[3])
	end
	return ("rgba(%d, %d, %d, %s)"):format(c[1], c[2], c[3], tostring(math.floor(c[4] * 100 + 0.5) / 100))
end

-- JavaScript's string order (code units), not the locale's
local function bytes_lt(a, b)
	for i = 1, math.min(#a, #b) do
		local x, y = a:byte(i), b:byte(i)
		if x ~= y then
			return x < y
		end
	end
	return #a < #b
end

--- The mark kinds in VS Code's paint order for this palette (later ones paint over).
function M.order(pal)
	local kinds = {}
	for k in pairs(M.ZINDEX) do
		if pal[k] then
			kinds[#kinds + 1] = k
		end
	end
	table.sort(kinds, function(a, b)
		if M.ZINDEX[a] ~= M.ZINDEX[b] then
			return M.ZINDEX[a] < M.ZINDEX[b]
		end
		local ca, cb = css(pal[a]), css(pal[b])
		if ca ~= cb then
			return bytes_lt(ca, cb)
		end
		return a < b
	end)
	return kinds
end

--- VS Code's three lanes for a canvas `w` pixels wide, after the 1-pixel border:
--- left and right a third each (rounded down), the centre the rest. { x0, x1 } each.
function M.lanes(w)
	local rest = w - 1
	local side = math.floor(rest / 3)
	local centre = rest - 2 * side
	return {
		left = { 1, 1 + side },
		center = { 1 + side, 1 + side + centre },
		right = { 1 + side + centre, w },
		full = { 1, w },
	}
end

--- RGBA pixels (string) for `s` = {
---   w, h        image size in pixels
---   dpr         image pixels per VS Code pixel
---   ratio       image pixels per view row (the scroll height fills the image)
---   marks       { { top, bottom, kind } } in view rows, sorted by top
---   cursor      view row of the cursor's line top, or nil
---   slider      { top, bottom } in image pixels, or nil
---   palette     highlights.palette }
function M.raster(s)
	assert(ffi_ok, "LuaJIT ffi needed for images")
	local w, h = s.w, s.h
	local stride = w * 4
	local size = w * h * 4
	-- one buffer kept between frames of the same size (no garbage per frame)
	if not buffer or buffer_size ~= size then
		buffer, buffer_size = ffi.new("uint8_t[?]", size), size
	elseif not s.palette.background then
		ffi.fill(buffer, size, 0)
	end
	local px = buffer
	local pal = s.palette

	local scratch_before, scratch_after = ffi.new("uint8_t[?]", stride), ffi.new("uint8_t[?]", stride)

	--- canvas fillRect (source-over) of whole pixels [x0, x1) x [y0, y1)
	local function fill(x0, y0, x1, y1, c, strength)
		local a = c[4] * (strength or 1)
		x0, y0, x1, y1 = math.max(x0, 0), math.max(y0, 0), math.min(x1, w), math.min(y1, h)
		if a <= 0 or x1 <= x0 or y1 <= y0 then
			return
		end
		local r, g, b = c[1], c[2], c[3]
		local A = math.floor(a * 255 + 0.5)
		local bytes = (x1 - x0) * 4
		-- a row alike to the one above it (before painting) comes out alike: copied
		if A >= 255 then
			-- opaque: one row painted, the others copied
			local i = y0 * stride + x0 * 4
			for _ = x0, x1 - 1 do
				px[i], px[i + 1], px[i + 2], px[i + 3] = r, g, b, 255
				i = i + 4
			end
			local first = px + y0 * stride + x0 * 4
			for y = y0 + 1, y1 - 1 do
				ffi.copy(px + y * stride + x0 * 4, first, bytes)
			end
			return
		end
		local before, after = nil, nil
		if y1 - y0 > 2 then
			before, after = scratch_before, scratch_after
		end
		for y = y0, y1 - 1 do
			local i = y * stride + x0 * 4
			local row = px + i
			if before and y > y0 and ffi.C.memcmp(row, before, bytes) == 0 then
				ffi.copy(row, after, bytes)
				goto next_row
			end
			if before then
				ffi.copy(before, row, bytes)
			end
			for _ = x0, x1 - 1 do
				local da = px[i + 3]
				if da == 0 then
					px[i], px[i + 1], px[i + 2], px[i + 3] = r, g, b, A
				else
					local d = da / 255 * (1 - a)
					local oa = a + d
					px[i] = math.floor((r * a + px[i] * d) / oa + 0.5)
					px[i + 1] = math.floor((g * a + px[i + 1] * d) / oa + 0.5)
					px[i + 2] = math.floor((b * a + px[i + 2] * d) / oa + 0.5)
					px[i + 3] = math.floor(oa * 255 + 0.5)
				end
				i = i + 4
			end
			if after then
				ffi.copy(after, row, bytes)
			end
			::next_row::
		end
	end

	-- 1. background: one row painted, the others copied
	if pal.background then
		local bg = pal.background
		local r, g, b = bit.rshift(bg, 16), bit.band(bit.rshift(bg, 8), 0xff), bit.band(bg, 0xff)
		for x = 0, w - 1 do
			local i = x * 4
			px[i], px[i + 1], px[i + 2], px[i + 3] = r, g, b, 255
		end
		for y = 1, h - 1 do
			ffi.copy(px + y * stride, px, stride)
		end
	end

	-- 2. marks: at least MIN_MARK_PX tall (centred, kept inside), touching ones merged
	local ratio = s.ratio
	local lanes = M.lanes(w)
	local min_h = math.floor(M.MIN_MARK_PX * s.dpr)
	local half = math.floor(min_h / 2)
	local by_kind = {}
	for _, m in ipairs(s.marks) do
		local l = by_kind[m[3]]
		if not l then
			l = {}
			by_kind[m[3]] = l
		end
		l[#l + 1] = m
	end
	for _, kind in ipairs(M.order(pal)) do
		local list = by_kind[kind]
		if list then
			local lane, c = lanes[M.LANE[kind]], pal[kind]
			local p1, p2
			for _, m in ipairs(list) do
				local y1 = math.floor(m[1] * ratio)
				local y2 = math.floor(m[2] * ratio)
				if y2 - y1 < min_h then
					local yc = math.floor((y1 + y2) / 2)
					if yc < half then
						yc = half
					elseif yc + half > h then
						yc = h - half
					end
					y1, y2 = yc - half, yc + half
				end
				if not p1 then
					p1, p2 = y1, y2
				elseif y1 > p2 + 1 then
					fill(lane[1], p1, lane[2], p2, c)
					p1, p2 = y1, y2
				elseif y2 > p2 then
					p2 = y2
				end
			end
			if p1 then
				fill(lane[1], p1, lane[2], p2, c)
			end
		end
	end

	-- 3. cursor
	if s.cursor and pal.cursor then
		local ch = math.max(1, math.floor(M.CURSOR_PX * s.dpr))
		local hc = math.floor(ch / 2)
		local yc = math.floor(s.cursor * ratio)
		if yc < hc then
			yc = hc
		elseif yc + hc > h then
			yc = h - hc
		end
		fill(lanes.full[1], yc - hc, lanes.full[2], yc - hc + ch, pal.cursor)
	end

	-- 4. border
	if pal.border then
		fill(0, 0, 1, h, pal.border, 0.5)
		fill(1, 0, w, 1, pal.border, 0.5)
	end

	-- 5. slider
	if s.slider and pal.thumb then
		fill(0, s.slider[1], w, s.slider[2], pal.thumb)
	end

	return ffi.string(px, w * h * 4)
end

M.available = ffi_ok

return M

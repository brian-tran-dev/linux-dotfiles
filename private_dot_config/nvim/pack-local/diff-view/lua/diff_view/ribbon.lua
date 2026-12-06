-- Anti-aliased connector ribbons for the image renderer (specs/multi-view.md "Image
-- connectors"), modelled on IntelliJ's diff divider: each block is a band whose top
-- and bottom edges are cubic Béziers from the left rows to the right rows, control
-- points at 30% / 70% of the width. The band is filled with the panes' line colours
-- (a left → right gradient when they differ) and outlined with a thin edge line.
--
-- Pure: ribbons and colours in, RGBA bytes out (LuaJIT ffi buffers). Coverage is
-- exact vertically and supersampled horizontally, so edges are smooth at any slope.
local ffi = require("ffi")

local M = {}

M.CTRL = 0.3 -- control points at CTRL and 1 - CTRL of the width
M.SAMPLES = 4 -- horizontal samples per pixel column

local A, B = M.CTRL, 1 - M.CTRL

local function bez_x(t)
	local u = 1 - t
	return 3 * u * u * t * A + 3 * u * t * t * B + t * t * t
end

local function bez_dx(t)
	local u = 1 - t
	return 3 * A * u * u + 6 * (B - A) * u * t + 3 * (1 - B) * t * t
end

--- Height fraction (0 at the left edge, 1 at the right) and its slope d/du at
--- horizontal position u in [0, 1].
function M.curve(u)
	local lo, hi = 0, 1
	for _ = 1, 28 do
		local mid = (lo + hi) / 2
		if bez_x(mid) < u then
			lo = mid
		else
			hi = mid
		end
	end
	local t = (lo + hi) / 2
	local s = t * t * (3 - 2 * t)
	local dx = bez_dx(t)
	local ds = dx > 1e-9 and (6 * t * (1 - t)) / dx or 0
	return s, ds
end

local shapes = {} -- width -> { s = double[], d = double[] }

local function shape(w)
	local sh = shapes[w]
	if sh then
		return sh
	end
	local n = w * M.SAMPLES
	sh = { s = ffi.new("double[?]", n), d = ffi.new("double[?]", n) }
	for k = 0, n - 1 do
		local s, d = M.curve((k + 0.5) / n)
		sh.s[k], sh.d[k] = s, d / w -- slope per pixel of width
	end
	shapes[w] = sh
	return sh
end

--- Vertical coverage of pixel row [y, y+1) by the span [a, b).
local function cover(y, a, b)
	local lo = a > y and a or y
	local hi = b < y + 1 and b or y + 1
	local c = hi - lo
	if c <= 0 then
		return 0
	end
	return c
end

local function byte(v)
	v = v + 0.5
	return v > 255 and 255 or (v < 0 and 0 or v)
end

local function rgb(c)
	return math.floor(c / 65536) % 256, math.floor(c / 256) % 256, c % 256
end

--- Rasterize ribbons.
--- spec = {
---   w, h: image size in px; ch: cell height in px (rows → px);
---   ribbons: { { lt, lb, rt, rb, kind } } in rows (fractional, screen-relative);
---   palette: kind -> { fill_l, fill_r, edge_l, edge_r } (0xRRGGBB);
---   stroke?: edge thickness px; min?: thinnest band px (zero-line side).
--- }
--- Returns the RGBA string (w*h*4 bytes, straight alpha).
function M.raster(spec)
	local w, h, ch = spec.w, spec.h, spec.ch
	local n = w * h
	if n <= 0 then
		return ""
	end
	local S = M.SAMPLES
	local sh = shape(w)
	-- premultiplied accumulation
	local acc = ffi.new("float[?]", n * 4)
	local stroke = spec.stroke or math.max(1, ch / 18)
	local min_px = spec.min or math.max(1.5, ch / 10)
	local half = stroke / 2
	local tops, bots, hts, hbs = {}, {}, {}, {}
	for _, rb in ipairs(spec.ribbons) do
		local pal = spec.palette[rb.kind]
		if pal then
			local lt, lb, rt, rbt = rb.lt * ch, rb.lb * ch, rb.rt * ch, rb.rb * ch
			local fr0, fg0, fb0 = rgb(pal.fill_l)
			local fr1, fg1, fb1 = rgb(pal.fill_r)
			local er0, eg0, eb0 = rgb(pal.edge_l)
			local er1, eg1, eb1 = rgb(pal.edge_r)
			for x = 0, w - 1 do
				local ymin, ymax = math.huge, -math.huge
				for k = 0, S - 1 do
					local i = x * S + k
					local s, d = sh.s[i], sh.d[i]
					local top = lt + (rt - lt) * s
					local bot = lb + (rbt - lb) * s
					local dt = (rt - lt) * d
					local db = (rbt - lb) * d
					if bot - top < min_px then
						local c = (top + bot) / 2
						top, bot = c - min_px / 2, c + min_px / 2
					end
					tops[k], bots[k] = top, bot
					-- vertical half-height of a line of thickness `stroke` at this slope
					hts[k] = half * math.sqrt(1 + dt * dt)
					hbs[k] = half * math.sqrt(1 + db * db)
					local a = top - hts[k]
					local b = bot + hbs[k]
					if a < ymin then
						ymin = a
					end
					if b > ymax then
						ymax = b
					end
				end
				local y0 = math.max(0, math.floor(ymin))
				local y1 = math.min(h - 1, math.ceil(ymax) - 1)
				if y0 <= y1 then
					local f = (x + 0.5) / w
					local fr = fr0 + (fr1 - fr0) * f
					local fg = fg0 + (fg1 - fg0) * f
					local fb = fb0 + (fb1 - fb0) * f
					local er = er0 + (er1 - er0) * f
					local eg = eg0 + (eg1 - eg0) * f
					local eb = eb0 + (eb1 - eb0) * f
					for y = y0, y1 do
						local fill, edge = 0, 0
						for k = 0, S - 1 do
							local top, bot = tops[k], bots[k]
							fill = fill + cover(y, top, bot)
							local e1 = cover(y, top - hts[k], top + hts[k])
							local e2 = cover(y, bot - hbs[k], bot + hbs[k])
							local e = e1 + e2
							edge = edge + (e > 1 and 1 or e)
						end
						fill, edge = fill / S, edge / S
						if fill > 0 or edge > 0 then
							local p = (y * w + x) * 4
							-- fill over existing, then edge over that (premultiplied "over")
							if fill > 0 then
								local inv = 1 - fill
								acc[p] = fr * fill + acc[p] * inv
								acc[p + 1] = fg * fill + acc[p + 1] * inv
								acc[p + 2] = fb * fill + acc[p + 2] * inv
								acc[p + 3] = fill + acc[p + 3] * inv
							end
							if edge > 0 then
								local inv = 1 - edge
								acc[p] = er * edge + acc[p] * inv
								acc[p + 1] = eg * edge + acc[p + 1] * inv
								acc[p + 2] = eb * edge + acc[p + 2] * inv
								acc[p + 3] = edge + acc[p + 3] * inv
							end
						end
					end
				end
			end
		end
	end
	local out = ffi.new("uint8_t[?]", n * 4)
	for i = 0, n - 1 do
		local p = i * 4
		local a = acc[p + 3]
		if a > 0.002 then
			local inv = 1 / a
			out[p] = byte(acc[p] * inv)
			out[p + 1] = byte(acc[p + 1] * inv)
			out[p + 2] = byte(acc[p + 2] * inv)
			out[p + 3] = byte(a * 255)
		end
	end
	return ffi.string(out, n * 4)
end

--- Pixel at (x, y) of an RGBA string (tests).
function M.pixel(rgba, w, x, y)
	local p = (y * w + x) * 4
	return rgba:byte(p + 1), rgba:byte(p + 2), rgba:byte(p + 3), rgba:byte(p + 4)
end

return M

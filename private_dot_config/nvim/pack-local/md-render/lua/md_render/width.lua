-- Display width of a byte string, measured per grapheme cluster like Neovim.
-- Pure-Lua twin of rust/src/width.rs; both must return identical results.
local T = require("md_render.width_table")
local S, E, W, C = T.s, T.e, T.w, T.c
local N = #S
local byte = string.byte

local EXTEND, EXTPICT, PREPEND, VS16UP = 1, 2, 4, 8

local M = {}

--- width, class of a codepoint
local function lookup(cp)
	if cp < 0x20 then
		return (cp == 9) and 1 or 2, 0
	end
	local lo, hi = 1, N
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		if cp < S[mid] then
			hi = mid - 1
		elseif cp > E[mid] then
			lo = mid + 1
		else
			return W[mid], C[mid]
		end
	end
	return 1, 0
end
M.lookup = lookup

local function hangul(cp)
	if (cp >= 0x1100 and cp <= 0x115F) or (cp >= 0xA960 and cp <= 0xA97C) then
		return 1 -- L
	elseif (cp >= 0x1160 and cp <= 0x11A7) or (cp >= 0xD7B0 and cp <= 0xD7C6) then
		return 2 -- V
	elseif (cp >= 0x11A8 and cp <= 0x11FF) or (cp >= 0xD7CB and cp <= 0xD7FB) then
		return 3 -- T
	elseif cp >= 0xAC00 and cp <= 0xD7A3 then
		return ((cp - 0xAC00) % 28 == 0) and 4 or 5 -- LV / LVT
	end
	return 0
end

local function is_control(cp)
	return cp < 0x20 or (cp >= 0x7F and cp <= 0x9F)
end

--- Decode one UTF-8 codepoint at byte index i (1-based).
--- Returns cp, length; cp is -1 for an invalid byte (length 1).
local function decode(s, i, n)
	local b = byte(s, i)
	if b < 0x80 then
		return b, 1
	end
	local need, cp, lo, hi
	if b >= 0xC2 and b <= 0xDF then
		need, cp = 1, b - 0xC0
	elseif b >= 0xE0 and b <= 0xEF then
		need, cp = 2, b - 0xE0
		lo = (b == 0xE0) and 0xA0 or 0x80
		hi = (b == 0xED) and 0x9F or 0xBF
	elseif b >= 0xF0 and b <= 0xF4 then
		need, cp = 3, b - 0xF0
		lo = (b == 0xF0) and 0x90 or 0x80
		hi = (b == 0xF4) and 0x8F or 0xBF
	else
		return -1, 1
	end
	if i + need > n then
		return -1, 1
	end
	for k = 1, need do
		local c = byte(s, i + k)
		local l, h = 0x80, 0xBF
		if k == 1 and lo then
			l, h = lo, hi
		end
		if c < l or c > h then
			return -1, 1
		end
		cp = cp * 64 + (c - 0x80)
	end
	return cp, need + 1
end
M.decode = decode

--- Display width of byte range [i, j] of s (defaults: whole string).
function M.width(s, i, j)
	i = i or 1
	j = j or #s
	local total, cw, have = 0, 0, false
	local first_vs16 = false
	local ri_run, prev_ri = 0, false
	local pict = 0 -- 0 none, 1 after ExtPict (+Extend*), 2 after ExtPict Extend* ZWJ
	local prev_prepend, prev_control, prev_h = false, false, 0
	local ncp = 0 -- codepoints in the current cluster
	local p = i
	local n = j
	while p <= n do
		local cp, len = decode(s, p, n)
		if cp < 0 then
			total = total + cw
			cw, have, ncp = 4, true, 1
			first_vs16, ri_run, prev_ri, pict = false, 0, false, 0
			prev_prepend, prev_control, prev_h = false, true, 0
		else
			local w, c = lookup(cp)
			local h = hangul(cp)
			local ri = cp >= 0x1F1E6 and cp <= 0x1F1FF
			local ctrl = is_control(cp)
			local join = false
			if have and cp >= 0x80 and not ctrl and not prev_control then
				if c % 2 == 1 then -- EXTEND (includes ZWJ)
					join = true
				elseif prev_prepend then
					join = true
				elseif math.floor(c / 2) % 2 == 1 and pict == 2 then
					join = true
				elseif ri and prev_ri and ri_run % 2 == 1 then
					join = true
				elseif h ~= 0 and prev_h ~= 0 then
					if prev_h == 1 then
						join = (h == 1 or h == 2 or h == 4 or h == 5)
					elseif prev_h == 2 or prev_h == 4 then
						join = (h == 2 or h == 3)
					else
						join = (h == 3)
					end
				end
			end
			if join then
				-- U+FE0F upgrades width only directly after the cluster's first codepoint.
				if cp == 0xFE0F and ncp == 1 and first_vs16 then
					cw = 2
				end
				ncp = ncp + 1
			else
				ncp = 1
				total = total + cw
				cw, have = w, true
				first_vs16 = math.floor(c / 8) % 2 == 1
				ri_run, pict = 0, 0
			end
			if ri then
				ri_run = ri_run + 1
			end
			prev_ri = ri
			if math.floor(c / 2) % 2 == 1 then
				pict = 1
			elseif cp == 0x200D then
				pict = (pict == 1) and 2 or 0
			elseif c % 2 == 1 then
				if pict ~= 1 then
					pict = 0
				end
			else
				pict = 0
			end
			prev_prepend = math.floor(c / 4) % 2 == 1
			prev_control = ctrl
			prev_h = h
		end
		p = p + len
	end
	return total + cw
end

return M

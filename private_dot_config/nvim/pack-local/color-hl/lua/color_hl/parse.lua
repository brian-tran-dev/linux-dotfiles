-- Pure line parser: finds #RGB / #RGBA / #RRGGBB colors and Vim color names.
-- Mirrors nvim-colorizer.lua's default matching rules.
local M = {}

local byte = string.byte
local floor = math.floor

local function is_alnum(b)
	return b and ((b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122))
end

local function hex_val(b)
	if not b then
		return nil
	end
	if b >= 48 and b <= 57 then
		return b - 48
	elseif b >= 65 and b <= 70 then
		return b - 55
	elseif b >= 97 and b <= 102 then
		return b - 87
	end
end

---@type table<string, string>|nil  word -> "rrggbb"
local names

--- Color names from nvim_get_color_map(): lowercase ("lightblue") and
--- camelcase as defined ("LightBlue"). Uppercase ("LIGHTBLUE") is not matched.
---@return table<string, string>
function M.names()
	if not names then
		names = {}
		for name, value in pairs(vim.api.nvim_get_color_map()) do
			local hex = string.format("%06x", value)
			names[name:lower()] = hex
			names[name] = hex
		end
	end
	return names
end

---@class ColorHlOpts
---@field names boolean
---@field RGB boolean   #rgb
---@field RGBA boolean  #rgba (alpha premultiplied, like colorizer)
---@field RRGGBB boolean

---@param line string
---@param opts ColorHlOpts
---@return { [1]: integer, [2]: integer, [3]: string }[] matches  {start_col (0-based), end_col (exclusive), "rrggbb"}
function M.parse_line(line, opts)
	local out = {}
	local len = #line

	-- Hex colors.
	local i = 1
	while true do
		local s = line:find("#", i, true)
		if not s then
			break
		end
		i = s + 1
		if not (s > 1 and is_alnum(byte(line, s - 1))) then
			local j = s + 1
			while j <= len and j - s <= 6 and hex_val(byte(line, j)) do
				j = j + 1
			end
			local n = j - s - 1
			if not (j <= len and is_alnum(byte(line, j))) then
				local hex
				if n == 3 and opts.RGB then
					local r, g, b = hex_val(byte(line, s + 1)), hex_val(byte(line, s + 2)), hex_val(byte(line, s + 3))
					hex = string.format("%02x%02x%02x", r * 17, g * 17, b * 17)
				elseif n == 4 and opts.RGBA then
					local r, g, b = hex_val(byte(line, s + 1)), hex_val(byte(line, s + 2)), hex_val(byte(line, s + 3))
					local a = hex_val(byte(line, s + 4)) / 15
					hex = string.format("%02x%02x%02x", floor(r * 17 * a), floor(g * 17 * a), floor(b * 17 * a))
				elseif n == 6 and opts.RRGGBB then
					hex = line:sub(s + 1, s + 6):lower()
				end
				if hex then
					out[#out + 1] = { s - 1, j - 1, hex }
					i = j
				end
			end
		end
	end

	-- Color names (whole alphanumeric words only).
	if opts.names then
		local map = M.names()
		local hex_matches = #out
		for s, word, e in line:gmatch("()(%w+)()") do
			local hex = map[word]
			if hex then
				local inside = false
				for k = 1, hex_matches do
					if s - 1 >= out[k][1] and s - 1 < out[k][2] then
						inside = true
						break
					end
				end
				if not inside then
					out[#out + 1] = { s - 1, e - 1, hex }
				end
			end
		end
	end
	return out
end

--- Black text on bright colors, white on dark (same formula as colorizer).
---@param hex string "rrggbb"
---@return "Black"|"White"
function M.contrast_fg(hex)
	local r = tonumber(hex:sub(1, 2), 16)
	local g = tonumber(hex:sub(3, 4), 16)
	local b = tonumber(hex:sub(5, 6), 16)
	local luminance = (0.299 * r + 0.587 * g + 0.114 * b) / 255
	return luminance > 0.5 and "Black" or "White"
end

return M

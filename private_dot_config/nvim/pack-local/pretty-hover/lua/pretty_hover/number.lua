-- Show the number under the cursor in binary / octal / decimal / hexadecimal.
local M = {}

local DIGITS = "0123456789ABCDEF"
local MAX_EXACT = 2 ^ 53 -- larger values cannot be represented exactly in a Lua number

--- Convert a non-negative integer to `base`, grouping digits by 4 from the right.
---@param num integer
---@param base integer
---@return string
function M.to_base(num, base)
	if num == 0 then
		return "0"
	end
	local out, idx = "", 0
	while num > 0 do
		local rem = num % base
		out = DIGITS:sub(rem + 1, rem + 1) .. out
		num = math.floor(num / base)
		idx = idx + 1
		if idx % 4 == 0 and num > 0 then
			out = " " .. out
		end
	end
	return out
end

--- Group decimal digits by 3 from the right.
---@param digits string
---@return string
function M.pretty_decimal(digits)
	local out = digits:reverse():gsub("(%d%d%d)", "%1 "):reverse()
	return (out:gsub("^ ", ""))
end

--- Parse a numeric literal: decimal, 0x.., 0b.., 0o.., with optional `_` separators
--- and C-style `u`/`l` suffixes. Returns nil for anything else.
---@param word string
---@return integer|nil
function M.parse(word)
	if type(word) ~= "string" or word == "" then
		return nil
	end
	local s = word:gsub("^%-", ""):gsub("_", ""):lower()
	local n
	local hex = s:match("^0x(%x+)[ul]*$")
	if hex then
		n = tonumber(hex, 16)
	elseif s:match("^0b[01]+$") then
		n = tonumber(s:sub(3), 2)
	elseif s:match("^0o[0-7]+$") then
		n = tonumber(s:sub(3), 8)
	else
		local dec = s:match("^(%d+)[ul]*$")
		n = dec and tonumber(dec, 10)
	end
	if not n or n >= MAX_EXACT then
		return nil
	end
	return n
end

---@param n integer
---@return string[]
function M.representations(n)
	return {
		"### Number types:",
		"---",
		"Binary: 0b" .. M.to_base(n, 2),
		"Octal: 0o" .. M.to_base(n, 8),
		"Decimal: " .. M.pretty_decimal(string.format("%d", n)),
		"Hexadecimal: 0x" .. M.to_base(n, 16),
	}
end

--- Representations for the word under the cursor, or nil if it is not a number.
---@return string[]|nil
function M.under_cursor()
	local n = M.parse(vim.fn.expand("<cword>"))
	return n and M.representations(n) or nil
end

return M

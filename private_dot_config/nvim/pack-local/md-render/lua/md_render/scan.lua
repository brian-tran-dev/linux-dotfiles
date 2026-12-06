-- Block-level line scanner (pure Lua twin of rust/src/scan.rs).
-- Classifies every line without treesitter. Output: flat list, 4 ints per line:
--   kind, aux, c1, c2   (columns are 0-based byte offsets)
local tablecore = require("md_render.tablecore")
local byte = string.byte

local M = {}

M.K = {
	NONE = 0,
	HEADING = 1, -- aux level, c1 first '#', c2 after the '#' run
	FENCE_OPEN = 2, -- c1 fence start, c2 info string start
	FENCE_BODY = 3,
	FENCE_CLOSE = 4, -- c1 fence start, c2 fence end
	LIST = 5, -- aux marker byte (0 = ordered), c1 marker col, c2 after marker
	CHECKBOX = 6, -- aux state byte, c1 marker col, c2 '[' col
	QUOTE = 7, -- aux callout type (0 plain), c1 first '>'
	CALLOUT = 8, -- aux callout type, c1 first '>', c2 '[' col
	HR = 9, -- c1 start, c2 end
	TABLE = 10, -- aux 1 header, 2 delimiter, 0 body
	FRONT = 11, -- YAML/TOML front matter
}
local K = M.K

-- Callout names -> type id (shared with Rust; keep in sync).
M.CALLOUTS = {
	note = 1, tip = 2, important = 3, warning = 4, caution = 5,
	abstract = 6, summary = 6, tldr = 6, info = 7, todo = 8,
	success = 9, check = 9, done = 9, question = 10, help = 10, faq = 10,
	failure = 11, fail = 11, missing = 11, danger = 12, error = 12,
	bug = 13, example = 14, quote = 15, cite = 15,
}

local function lead_spaces(line)
	local k = 0
	while byte(line, k + 1) == 32 do
		k = k + 1
	end
	return k
end

local function is_blank(line)
	return not line:find("[^ \t]")
end

local function fence_open(line)
	local ind = lead_spaces(line)
	if ind > 3 then
		return nil
	end
	local ch = byte(line, ind + 1)
	if ch ~= 96 and ch ~= 126 then
		return nil
	end
	local r = 0
	while byte(line, ind + 1 + r) == ch do
		r = r + 1
	end
	if r < 3 then
		return nil
	end
	local rest_start = ind + r + 1
	if ch == 96 and line:find("`", rest_start, true) then
		return nil
	end
	local info = rest_start
	while byte(line, info) == 32 or byte(line, info) == 9 do
		info = info + 1
	end
	return ch, r, ind, info - 1
end

local function fence_close(line, ch, len)
	local ind = lead_spaces(line)
	if ind > 3 or byte(line, ind + 1) ~= ch then
		return nil
	end
	local r = 0
	while byte(line, ind + 1 + r) == ch do
		r = r + 1
	end
	if r < len then
		return nil
	end
	if line:find("[^ \t]", ind + r + 1) then
		return nil
	end
	return ind, ind + r
end

local function heading(line)
	local ind = lead_spaces(line)
	if ind > 3 then
		return nil
	end
	local r = 0
	while byte(line, ind + 1 + r) == 35 do
		r = r + 1
	end
	if r < 1 or r > 6 then
		return nil
	end
	local nb = byte(line, ind + 1 + r)
	if nb ~= nil and nb ~= 32 and nb ~= 9 then
		return nil
	end
	return r, ind, ind + r
end

local function hr(line)
	local ind = lead_spaces(line)
	if ind > 3 then
		return nil
	end
	local ch = byte(line, ind + 1)
	if ch ~= 45 and ch ~= 42 and ch ~= 95 then
		return nil
	end
	local count = 0
	for k = ind + 1, #line do
		local b = byte(line, k)
		if b == ch then
			count = count + 1
		elseif b ~= 32 and b ~= 9 then
			return nil
		end
	end
	if count < 3 then
		return nil
	end
	return ind, #line
end

local function has_pipe(line)
	if not line:find("|", 1, true) then
		return false
	end
	for k = 1, #line do
		if byte(line, k) == 124 and byte(line, k - 1) ~= 92 then
			return true
		end
	end
	return false
end
M.has_pipe = has_pipe

local function list_item(line)
	local k = 1
	while byte(line, k) == 32 or byte(line, k) == 9 do
		k = k + 1
	end
	local b = byte(line, k)
	local mstart, mend, aux
	if b == 45 or b == 42 or b == 43 then
		mstart, mend, aux = k, k, b
	elseif b and b >= 48 and b <= 57 then
		local d = k
		while byte(line, d) and byte(line, d) >= 48 and byte(line, d) <= 57 do
			d = d + 1
		end
		if d - k > 9 then
			return nil
		end
		local p = byte(line, d)
		if p ~= 46 and p ~= 41 then
			return nil
		end
		mstart, mend, aux = k, d, 0
	else
		return nil
	end
	local after = byte(line, mend + 1)
	if after ~= nil and after ~= 32 and after ~= 9 then
		return nil
	end
	-- task list checkbox
	local q = mend + 1
	while byte(line, q) == 32 or byte(line, q) == 9 do
		q = q + 1
	end
	if q > mend + 1 and byte(line, q) == 91 and byte(line, q + 2) == 93 then
		local st = byte(line, q + 1)
		local tail = byte(line, q + 3)
		if (st == 32 or st == 120 or st == 88 or st == 46 or st == 111 or st == 45) and (tail == nil or tail == 32 or tail == 9) then
			return K.CHECKBOX, st, mstart - 1, q - 1
		end
	end
	return K.LIST, aux, mstart - 1, mend
end

local function callout(line, ind)
	-- "> [!TYPE]" ; returns type id, '[' col
	local k = ind + 2
	if byte(line, k) == 32 then
		k = k + 1
	end
	if byte(line, k) ~= 91 or byte(line, k + 1) ~= 33 then
		return nil
	end
	local e = line:find("]", k + 2, true)
	if not e then
		return nil
	end
	local name = line:sub(k + 2, e - 1)
	if not name:match("^[%a%-]+$") then
		return nil
	end
	return M.CALLOUTS[name:lower()] or 1, k - 1
end

--- Front matter opener on the first line: returns "-" (YAML) or "+" (TOML), else nil.
--- (Shared with the incremental re-scan in init.lua, which must know when an edit
--- far below can still change the front matter.)
function M.front_open(line)
	if line:match("^%-%-%-%s*$") then
		return "-"
	elseif line:match("^%+%+%+%s*$") then
		return "+"
	end
	return nil
end

--- Does `line` close front matter opened with `open` ("-" or "+")?
function M.front_close(line, open)
	return line:match(open == "-" and "^[%-%.][%-%.][%-%.]%s*$" or "^%+%+%+%s*$") ~= nil
end

---@param lines string[]
---@return integer[] flat (kind, aux, c1, c2) per line
function M.scan(lines)
	local out = {}
	local n = #lines
	local function put(i, kind, aux, c1, c2)
		local b = (i - 1) * 4
		out[b + 1], out[b + 2], out[b + 3], out[b + 4] = kind, aux or 0, c1 or 0, c2 or 0
	end

	local i = 1
	-- front matter
	local fopen = n > 0 and M.front_open(lines[1])
	if fopen then
		for j = 2, n do
			if M.front_close(lines[j], fopen) then
				for k = 1, j do
					put(k, K.FRONT)
				end
				i = j + 1
				break
			end
		end
	end

	local fch, flen
	local callout_type = 0
	local in_table = false
	while i <= n do
		local line = lines[i]
		if fch then
			local c1, c2 = fence_close(line, fch, flen)
			if c1 then
				put(i, K.FENCE_CLOSE, 0, c1, c2)
				fch = nil
			else
				put(i, K.FENCE_BODY)
			end
		elseif is_blank(line) then
			put(i, K.NONE)
			callout_type, in_table = 0, false
		else
			local kind_done = false
			local ch, r, c1, c2 = fence_open(line)
			if ch then
				put(i, K.FENCE_OPEN, 0, c1, c2)
				fch, flen = ch, r
				callout_type, in_table = 0, false
				kind_done = true
			end
			if not kind_done then
				local lvl, h1, h2 = heading(line)
				if lvl then
					put(i, K.HEADING, lvl, h1, h2)
					callout_type, in_table = 0, false
					kind_done = true
				end
			end
			if not kind_done and in_table then
				if has_pipe(line) then
					put(i, K.TABLE, 0, 0, 0)
					kind_done = true
				else
					in_table = false
				end
			end
			if not kind_done and i < n and has_pipe(line) then
				local dcells = tablecore.delimiter(lines[i + 1])
				local hcells = dcells and tablecore.split(line)
				if hcells and #hcells == #dcells then
					put(i, K.TABLE, 1, 0, 0)
					put(i + 1, K.TABLE, 2, 0, 0)
					in_table, callout_type = true, 0
					i = i + 1
					kind_done = true
				end
			end
			if not kind_done then
				local a, b = hr(line)
				if a then
					put(i, K.HR, 0, a, b)
					callout_type = 0
					kind_done = true
				end
			end
			if not kind_done then
				local ind = lead_spaces(line)
				if ind <= 3 and byte(line, ind + 1) == 62 then
					local t, col = callout(line, ind)
					if t then
						callout_type = t
						put(i, K.CALLOUT, t, ind, col)
					else
						put(i, K.QUOTE, callout_type, ind, 0)
					end
					kind_done = true
				else
					callout_type = 0
				end
			end
			if not kind_done then
				local kind, aux, l1, l2 = list_item(line)
				if kind then
					put(i, kind, aux, l1, l2)
				else
					put(i, K.NONE)
				end
			end
		end
		i = i + 1
	end
	return out
end

return M

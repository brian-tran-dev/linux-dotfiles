-- Panel titles too long for one row (specs/layout.md "Panel titles"): wrapping and
-- the text of the header strip. Pure functions; layout.lua owns the windows.
local api = vim.api

local M = {}

local function width(s)
	return api.nvim_strwidth(s)
end

local function chars(s)
	local out = {}
	for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		out[#out + 1] = ch
	end
	return out
end

local function rtrim(s)
	return (s:gsub("%s+$", ""))
end

-- Separators that start a line rather than end one ("a · b" breaks before "·").
local LEADING = { ["·"] = true, ["→"] = true, ["←"] = true }

-- Pieces that each end at a break point: after a space or a "/". Extra spaces stay
-- with the piece before them; a lone separator goes with the piece after it.
local function pieces(text)
	local raw, cur = {}, ""
	for _, ch in ipairs(chars(text)) do
		cur = cur .. ch
		if ch == " " or ch == "/" then
			raw[#raw + 1] = cur
			cur = ""
		end
	end
	if cur ~= "" then
		raw[#raw + 1] = cur
	end
	local out, carry = {}, ""
	for _, p in ipairs(raw) do
		if p:match("^%s+$") and carry ~= "" then
			carry = carry .. p
		elseif p:match("^%s+$") and #out > 0 then
			out[#out] = out[#out] .. p
		elseif LEADING[rtrim(p)] then
			carry = carry .. p
		else
			out[#out + 1] = carry .. p
			carry = ""
		end
	end
	if carry ~= "" then
		out[#out + 1] = carry
	end
	return out
end

--- Wrap `text` into lines of at most `avail` display cells, breaking after spaces
--- and slashes; a piece longer than a whole line is cut by characters.
---@param text string
---@param avail integer
---@return string[]
function M.wrap(text, avail)
	local lines, cur, curw = {}, "", 0
	local function push()
		lines[#lines + 1] = rtrim(cur)
		cur, curw = "", 0
	end
	for _, p in ipairs(pieces(text)) do
		local pw, trimmed = width(p), width(rtrim(p))
		if curw + trimmed <= avail then
			cur, curw = cur .. p, curw + pw
		else
			if curw > 0 then
				push()
			end
			if trimmed <= avail then
				cur, curw = p, pw
			else
				for _, ch in ipairs(chars(p)) do
					local cw = width(ch)
					if curw + cw > avail and ch ~= " " then
						push()
					end
					if not (curw == 0 and ch == " ") then
						cur, curw = cur .. ch, curw + cw
					end
				end
			end
		end
	end
	if cur ~= "" or #lines == 0 then
		push()
	end
	return lines
end

--- `text` wrapped into at most `max_lines` lines of `avail` cells. When it needs
--- more, the middle is cut out ("…"), keeping more of the end (the file name).
---@return string[]
function M.fit(text, avail, max_lines)
	local lines = M.wrap(text, avail)
	if #lines <= max_lines then
		return lines
	end
	local cs = chars(text)
	local n = #cs
	local cut = math.max(1, n - avail * max_lines + 1)
	local step = math.max(1, math.floor(avail / 4))
	while cut < n do
		local head = math.floor((n - cut) * 0.4)
		local t = table.concat(cs, "", 1, head) .. "…" .. table.concat(cs, "", head + cut + 1, n)
		lines = M.wrap(t, avail)
		if #lines <= max_lines then
			return lines
		end
		cut = cut + step
	end
	return { "…" }
end

--- Lines for one panel title: "[N] " then the title, continuation lines indented
--- under the title. `nil` when the panel is too narrow to wrap in.
---@param num integer
---@param title string
---@param win_width integer
---@param max_lines integer
---@return { prefix: string, lines: string[] }
function M.title_lines(num, title, win_width, max_lines)
	local prefix = ("[%d] "):format(num)
	local avail = win_width - width(prefix)
	if width(prefix) + width(title) <= win_width or avail < 8 then
		return { prefix = prefix, lines = { title } }
	end
	return { prefix = prefix, lines = M.fit(title, avail, max_lines) }
end

-- `text` cut to at most `cells` display cells.
local function clip(text, cells)
	if width(text) <= cells then
		return text
	end
	local out, w = "", 0
	for _, ch in ipairs(chars(text)) do
		local cw = width(ch)
		if w + cw > cells then
			break
		end
		out, w = out .. ch, w + cw
	end
	return out
end

--- Text and highlights of the header strip.
---@param cols { offset: integer, width: integer, prefix?: string, lines?: string[], current?: boolean }[]
---   main-area windows left to right; `offset` in cells from the strip's left edge
---@param total integer strip width
---@param height integer rows
---@param sep string vertical window separator character
---@return string[] lines, table[] hls  { row0, start_byte, end_byte, group }
function M.render(cols, total, height, sep)
	local lines, hls = {}, {}
	for r = 1, height do
		local s, w = "", 0
		local function pad(to)
			if to > w then
				s = s .. string.rep(" ", to - w)
				w = to
			end
		end
		local limit = total
		local function add(text, group)
			text = clip(text, math.max(0, limit - w))
			local start = #s
			s = s .. text
			w = w + width(text)
			if group and #text > 0 then
				hls[#hls + 1] = { r - 1, start, #s, group }
			end
		end
		for i, c in ipairs(cols) do
			pad(c.offset)
			limit = math.min(total, c.offset + c.width)
			local col_start = #s
			local group = c.current and "WinBar" or "WinBarNC"
			if c.prefix then
				local text = c.lines and c.lines[r]
				if r == 1 then
					add(rtrim(c.prefix), "DiffViewPanelNumber")
					add(" ")
				elseif text then
					add(string.rep(" ", width(c.prefix)))
				end
				if text then
					add(text)
				end
			end
			-- the column's own background, like its window's winbar would have
			pad(math.min(total, c.offset + c.width))
			hls[#hls + 1] = { r - 1, col_start, #s, group, 10 }
			if i < #cols and c.offset + c.width < total then
				limit = total
				add(sep, "WinSeparator")
			end
		end
		pad(total)
		lines[r] = s
	end
	return lines, hls
end

return M

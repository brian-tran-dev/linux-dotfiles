-- Pipe-table cell splitting and measurement (pure Lua twin of rust/src/table.rs).
local inline = require("md_render.inline")
local width = require("md_render.width").width
local byte, sub = string.byte, string.sub

local M = {}

--- Split a row into cells. Returns list of { cs, ce, closed } (1-based, inclusive;
--- ce < cs for an empty cell). `closed` is true when a pipe ends the cell.
function M.split(line)
	local n = #line
	local pipes = {}
	for k = 1, n do
		if byte(line, k) == 124 and byte(line, k - 1) ~= 92 then
			pipes[#pipes + 1] = k
		end
	end
	if #pipes == 0 then
		return nil
	end
	local fs = line:find("%S") or (n + 1)
	local ls = n
	while ls >= 1 and (byte(line, ls) == 32 or byte(line, ls) == 9) do
		ls = ls - 1
	end
	local cells = {}
	local start = 1
	for idx, p in ipairs(pipes) do
		if not (idx == 1 and p == fs) then
			cells[#cells + 1] = { start, p - 1, true }
		end
		start = p + 1
	end
	if not (pipes[#pipes] == ls) then
		cells[#cells + 1] = { start, n, false }
	end
	return cells
end

local function trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Is this line a delimiter row? Returns cells, aligns when it is.
function M.delimiter(line)
	local cells = M.split(line)
	if not cells or #cells == 0 then
		return nil
	end
	local aligns = {}
	for i, c in ipairs(cells) do
		local t = trim(sub(line, c[1], c[2]))
		if not t:match("^:?%-+:?$") then
			return nil
		end
		local l, r = t:sub(1, 1) == ":", t:sub(-1) == ":"
		aligns[i] = (l and r) and 2 or (r and 3) or (l and 1) or 0
	end
	return cells, aligns
end

--- Measure a table. rows: list of strings (header, delimiter, body...).
--- Returns a flat integer list, per cell:
---   row, start, end, wc, wr, kind, align, dash, nlinks, (col, type) * nlinks
--- Columns are 0-based byte offsets. kind: 0 header, 1 delimiter, 2 body.
--- `dash` is the insert column after the last '-' of a delimiter cell (else -1).
---@param rows string[]
---@param mode integer conceal mode (0 raw, 1 one char per hidden run, 2 hidden)
---@param icon_w integer display width added per link/image icon
function M.measure(rows, mode, icon_w)
	local out = {}
	local _, aligns = M.delimiter(rows[2] or "")
	aligns = aligns or {}
	for r, line in ipairs(rows) do
		local kind = (r == 1) and 0 or (r == 2) and 1 or 2
		local cells = M.split(line) or {}
		for ci, c in ipairs(cells) do
			local cs, ce = c[1], c[2]
			local text = ce >= cs and sub(line, cs, ce) or ""
			local wr = width(text)
			local wc, dash, links = wr, -1, nil
			if kind == 1 then
				local last = text:match(".*()%-")
				dash = last and (cs - 1 + last) or -1
			elseif text ~= "" then
				local hide, repl, l = inline.analyze(text)
				if mode ~= 0 then
					wc = width(inline.visible(text, mode, hide, repl))
				end
				links = l
			end
			local icons = {}
			if links then
				for _, lk in ipairs(links) do
					if lk[2] ~= 3 then
						icons[#icons + 1] = lk
					end
				end
			end
			-- icons are drawn as inline virtual text, so they always take space
			wc = wc + icon_w * #icons
			local n = #out
			out[n + 1] = r - 1
			out[n + 2] = cs - 1
			out[n + 3] = ce
			out[n + 4] = wc
			out[n + 5] = wr
			out[n + 6] = kind
			out[n + 7] = (kind == 1) and (aligns[ci] or 0) or 0
			out[n + 8] = dash
			out[n + 9] = #icons
			for k, lk in ipairs(icons) do
				out[n + 9 + 2 * k - 1] = cs - 1 + lk[1] - 1
				out[n + 9 + 2 * k] = lk[2]
			end
		end
	end
	return out
end

--- Links (link/image icons) in a whole line: flat list of (col, type), 0-based.
function M.links(line)
	local _, _, links = inline.analyze(line)
	local out = {}
	for _, lk in ipairs(links) do
		if lk[2] ~= 3 then
			out[#out + 1] = lk[1] - 1
			out[#out + 1] = lk[2]
		end
	end
	return out
end

return M

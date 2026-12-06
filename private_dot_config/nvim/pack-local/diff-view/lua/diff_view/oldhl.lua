-- Syntax highlight captures for text that is not in a highlighted buffer (old sides
-- shown as virtual lines, both sides of a read-only composite buffer, overlay floats).
-- A treesitter string parser per text version, created on first use; captures are
-- computed only for the lines asked for, then cached per line.
--
-- Tree-sitter's error recovery is quadratic on text that is mostly invalid for the
-- language (10,000 such lines: ~28 s, and the parse cannot be interrupted). Three
-- 200-line probes (start, middle, end) decide: clean or cheap text is parsed whole
-- (exact highlighting); text that parses slowly with errors is parsed in independent
-- 200-line windows on demand (bounded cost, highlighting may be off at window edges).
local M = {}

local MAX_BYTES = 4 * 1024 * 1024
local MAX_LINES = 100000
local PROBE = 200
local WINDOW = 200
local SLOW_MS_PER_LINE = 0.03
local MAX_WINDOWS = 24
local SKIP = { spell = true, nospell = true, conceal = true }

local uv = vim.uv

---@class DVOldHl
local H = {}
H.__index = H

--- Highlighter for `lines` (a text version) in filetype `ft`. Cheap until used.
---@param lines string[]
---@param ft string|nil
---@return DVOldHl
function M.new(lines, ft)
	return setmetatable({ lines = lines or {}, ft = ft, cache = {}, state = nil }, H)
end

local function parse_text(text, lang, injections)
	local ok, parser = pcall(vim.treesitter.get_string_parser, text, lang)
	if not ok or not parser then
		return nil
	end
	local okp = pcall(parser.parse, parser, injections)
	if not okp then
		return nil
	end
	return parser
end

local function slice(lines, first, last)
	return table.concat(lines, "\n", first, math.min(last, #lines))
end

function H:_init()
	if self.state ~= nil then
		return self.state
	end
	self.state = false
	local ft = self.ft
	local n = #self.lines
	if not ft or ft == "" or n == 0 or n > MAX_LINES then
		return false
	end
	local lang = vim.treesitter.language.get_lang(ft) or ft
	local ok_add, added = pcall(vim.treesitter.language.add, lang)
	if not ok_add or not added then
		return false
	end
	local text = table.concat(self.lines, "\n")
	if #text > MAX_BYTES then
		return false
	end
	local mode = "full"
	if n > PROBE * 3 then
		for _, first in ipairs({ 1, math.floor(n / 2), n - PROBE + 1 }) do
			local t = uv.hrtime()
			local p = parse_text(slice(self.lines, first, first + PROBE - 1), lang, false)
			local ms = (uv.hrtime() - t) / 1e6
			local trees = p and p:trees() or {}
			local err = trees[1] and trees[1]:root():has_error()
			if err and ms / PROBE > SLOW_MS_PER_LINE then
				mode = "window"
				break
			end
		end
	end
	if mode == "full" then
		local parser = parse_text(text, lang, true)
		if not parser then
			return false
		end
		self.state = { mode = "full", parser = parser, text = text, lang = lang }
	else
		self.state = { mode = "window", lang = lang, windows = {}, order = {} }
	end
	return self.state
end

--- Parser for window k (lines k*WINDOW+1 .. (k+1)*WINDOW), LRU-bounded.
function H:_window(k)
	local st = self.state
	local w = st.windows[k]
	if w then
		return w
	end
	local first = k * WINDOW + 1
	local text = slice(self.lines, first, first + WINDOW - 1)
	local parser = parse_text(text, st.lang, true)
	w = { parser = parser, text = text, base = first - 1 }
	st.windows[k] = w
	st.order[#st.order + 1] = k
	if #st.order > MAX_WINDOWS then
		local old = table.remove(st.order, 1)
		st.windows[old] = nil
	end
	return w
end

local query_cache = {}
local function hl_query(lang)
	local q = query_cache[lang]
	if q == nil then
		local ok, res = pcall(vim.treesitter.query.get, lang, "highlights")
		q = ok and res or false
		query_cache[lang] = q
	end
	return q or nil
end

--- Paint captures of `parser` (text starting at buffer row `base`) for lines
--- first..last (1-based, absolute) into `paint`.
function H:_paint(parser, text, base, first, last, paint)
	if not parser then
		return
	end
	parser:for_each_tree(function(tree, ltree)
		local lang = ltree:lang()
		local q = hl_query(lang)
		if not q then
			return
		end
		local ok_iter, iter = pcall(q.iter_captures, q, tree:root(), text, first - 1 - base, last - base)
		if not ok_iter then
			return
		end
		for id, node, metadata in iter do
			local name = q.captures[id]
			if name and not SKIP[name] and name:sub(1, 1) ~= "_" then
				local prio = 100
				local md = metadata and (metadata.priority or (metadata[id] and metadata[id].priority))
				if md then
					prio = tonumber(md) or 100
				end
				local sr, sc, er, ec = node:range()
				sr, er = sr + base, er + base
				local group = "@" .. name .. "." .. lang
				for row = math.max(sr, first - 1), math.min(er, last - 1) do
					local l = row + 1
					local line = self.lines[l] or ""
					local s = row == sr and sc or 0
					local e = row == er and ec or #line
					if e > #line then
						e = #line
					end
					if s < e then
						local p = paint[l]
						if not p then
							p = { hl = {}, pr = {} }
							paint[l] = p
						end
						for b = s, e - 1 do
							if (p.pr[b] or -1) <= prio then
								p.hl[b] = group
								p.pr[b] = prio
							end
						end
					end
				end
			end
		end
	end)
end

--- Compute captures for lines first..last (1-based) that are not cached yet.
function H:prepare(first, last)
	first = math.max(1, first)
	last = math.min(#self.lines, last)
	local need_first, need_last
	for l = first, last do
		if self.cache[l] == nil then
			need_first = need_first or l
			need_last = l
		end
	end
	if not need_first then
		return
	end
	local st = self:_init()
	local paint = {}
	if st and st.mode == "full" then
		self:_paint(st.parser, st.text, 0, need_first, need_last, paint)
	elseif st then
		for k = math.floor((need_first - 1) / WINDOW), math.floor((need_last - 1) / WINDOW) do
			local w = self:_window(k)
			local a = math.max(need_first, w.base + 1)
			local b = math.min(need_last, w.base + WINDOW)
			self:_paint(w.parser, w.text, w.base, a, b, paint)
		end
	end
	for l = need_first, need_last do
		if self.cache[l] == nil then
			local runs = {}
			local p = paint[l]
			if p then
				local line = self.lines[l] or ""
				local cur, start = nil, 0
				for b = 0, #line do
					local g = b < #line and p.hl[b] or nil
					if g ~= cur then
						if cur then
							runs[#runs + 1] = { start, b, cur }
						end
						cur, start = g, b
					end
				end
			end
			self.cache[l] = runs
		end
	end
end

--- Captures of one line: sorted, non-overlapping { {start_byte, end_byte, group}, ... }.
---@param lnum integer 1-based
function H:line(lnum)
	if self.cache[lnum] == nil then
		self:prepare(lnum, lnum)
	end
	return self.cache[lnum] or {}
end

--- "full", "window" or nil (no highlighting): tests.
function H:mode()
	local st = self:_init()
	return st and st.mode or nil
end

--- Drop the parser and cached captures.
function H:free()
	self.state = false
	self.cache = {}
	self.lines = {}
end

return M

-- Scopes for the sticky header (specs/scopes.md): VS Code's three models, tried in
-- its order: the outline (aerial's symbols: LSP, treesitter or markdown), syntax folds
-- (treesitter's folds query), indentation. An element is { s = first line, e = last
-- line, c = children sorted by start, the longer first, k = its kind (LSP symbol kind
-- name, for its icon; nil for a plain block) }. Lines are 1-based.
local api = vim.api

local M = {}

local function cmp(a, b)
	if a.s ~= b.s then
		return a.s < b.s
	end
	return a.e > b.e
end

----------------------------------------------------------------------------------------
-- Outline: aerial's symbol tree (VS Code's StickyModelFromCandidateOutlineProvider)
----------------------------------------------------------------------------------------

-- aerial replaces its items table on every update: the tree is cached per table
local outline_cache = setmetatable({}, { __mode = "k" })

local function name_line(it)
	return it.selection_range and it.selection_range.lnum or it.lnum
end

-- An element runs from the symbol's name line to the end of its range. A one-line
-- child is skipped; a child on its parent's name line gives way to its own children.
local function from_symbol(it, prev)
	local kids = {}
	for _, ch in ipairs(it.children or {}) do
		local cs = name_line(ch)
		if cs ~= ch.end_lnum then
			if cs ~= prev then
				kids[#kids + 1] = from_symbol(ch, cs)
			else
				for _, sub in ipairs(ch.children or {}) do
					kids[#kids + 1] = from_symbol(sub, cs)
				end
			end
		end
	end
	table.sort(kids, cmp)
	return { s = name_line(it), e = it.end_lnum or it.lnum, c = kids, k = it.kind }
end

---@return table|nil root
function M.outline(buf)
	local ok, data = pcall(require, "aerial.data")
	if not ok then
		return nil
	end
	local okg, bd = pcall(data.get, buf)
	if not okg or not bd or type(bd.items) ~= "table" or not bd.items[1] then
		return nil
	end
	local root = outline_cache[bd.items]
	if not root then
		local kids = {}
		for _, it in ipairs(bd.items) do
			kids[#kids + 1] = from_symbol(it, name_line(it))
		end
		table.sort(kids, cmp)
		root = { c = kids }
		outline_cache[bd.items] = root
	end
	return root
end

----------------------------------------------------------------------------------------
-- Syntax folds: treesitter's folds query over the lines in view (VS Code's folding
-- provider model). Only for buffers already highlighted by treesitter, so it never
-- starts a full parse.
----------------------------------------------------------------------------------------

-- A fold's node type as an LSP symbol kind (aerial's names), first match; control flow
-- as Keyword; other blocks have none.
local KINDS = {
	{ "^table", "Object" }, -- before "constructor": Lua's table_constructor
	{ "method", "Method" },
	{ "constructor", "Constructor" },
	{ "function", "Function" },
	{ "lambda", "Function" },
	{ "closure", "Function" },
	{ "func_literal", "Function" },
	{ "class", "Class" },
	{ "struct", "Struct" },
	{ "interface", "Interface" },
	{ "trait", "Interface" },
	{ "protocol", "Interface" },
	{ "enum", "Enum" },
	{ "impl", "Class" },
	{ "namespace", "Namespace" },
	{ "module", "Module" },
	{ "^mod_", "Module" },
	{ "package", "Package" },
	{ "section", "Interface" }, -- markdown headings, as aerial names them
	{ "heading", "Interface" },
	-- control flow: aerial's Keyword icon
	{ "^if", "Keyword" },
	{ "^else", "Keyword" },
	{ "elif", "Keyword" },
	{ "^for", "Keyword" },
	{ "while", "Keyword" },
	{ "loop", "Keyword" },
	{ "repeat", "Keyword" },
	{ "^do_", "Keyword" },
	{ "switch", "Keyword" },
	{ "^match", "Keyword" },
	{ "^case", "Keyword" },
	{ "^try", "Keyword" },
	{ "catch", "Keyword" },
	{ "except", "Keyword" },
	{ "^with", "Keyword" },
	{ "table", "Object" },
	{ "object", "Object" },
	{ "dictionary", "Object" },
	{ "hash", "Object" },
	{ "array", "Array" },
}

---@param ntype string treesitter node type
---@return string|nil
function M.kind_of(ntype)
	for _, k in ipairs(KINDS) do
		if ntype:find(k[1]) then
			return k[2]
		end
	end
	return nil
end

---@param lo integer first line of interest
---@param hi integer last line of interest
---@return table|nil root
function M.folds(buf, lo, hi)
	local ts = vim.treesitter
	if not (ts.highlighter and ts.highlighter.active[buf]) then
		return nil
	end
	local ok, parser = pcall(ts.get_parser, buf, nil, { error = false })
	if not ok or not parser then
		return nil
	end
	local okq, query = pcall(ts.query.get, parser:lang(), "folds")
	if not okq or not query then
		return nil
	end
	local okp, trees = pcall(parser.parse, parser)
	local tree = okp and trees and trees[1]
	if not tree then
		return nil
	end
	local ends, types = {}, {}
	for id, node in query:iter_captures(tree:root(), buf, lo - 1, hi) do
		if query.captures[id] == "fold" then
			local sr, _, er, ec = node:range()
			if ec == 0 and er > sr then
				er = er - 1
			end
			local s, e = sr + 1, er + 1
			if e > s and (ends[s] or 0) < e then
				ends[s], types[s] = e, node:type()
			end
		end
	end
	local list = {}
	for s, e in pairs(ends) do
		list[#list + 1] = { s = s, e = e, c = {}, k = M.kind_of(types[s]) }
	end
	table.sort(list, cmp)
	local root = { c = {} }
	local stack = { root }
	for _, el in ipairs(list) do
		while #stack > 1 and stack[#stack].e < el.e do
			stack[#stack] = nil
		end
		local parent = stack[#stack]
		parent.c[#parent.c + 1] = el
		stack[#stack + 1] = el
	end
	return root
end

----------------------------------------------------------------------------------------
-- Indentation (VS Code's IndentRangeProvider): a line followed by deeper lines starts
-- a region that ends at the last deeper non-blank line; the element ends one line
-- after it, as VS Code turns a folding region into an element. Whole buffer, cached
-- per change tick.
----------------------------------------------------------------------------------------

local indent_cache = {} ---@type table<integer, { tick: integer, root: table }>

--- Pure: the element tree for lines with indent widths `ind` (-1 = blank).
function M.indent_tree(ind, n)
	local root = { c = {} }
	local stack_el, stack_ind = { root }, { -1 }
	local last = 0 -- last non-blank line
	local sp = 1
	for i = 1, n + 1 do
		local w = i <= n and ind[i] or -1
		if i > n or w >= 0 then
			local closing = i > n and -1 or w
			while sp > 1 and stack_ind[sp] >= closing do
				local el = stack_el[sp]
				stack_el[sp], stack_ind[sp] = nil, nil
				sp = sp - 1
				if last > el.s then
					el.e = last + 1
					local parent = stack_el[sp]
					local pc = parent.c
					pc[#pc + 1] = el
				end
			end
			if i <= n then
				sp = sp + 1
				stack_el[sp], stack_ind[sp] = { s = i, c = {} }, w
				last = i
			end
		end
	end
	return root
end

function M.indent_widths(lines, tabstop)
	local ind = {}
	local byte = string.byte
	for i = 1, #lines do
		local l = lines[i]
		local w, k, len = 0, 1, #l
		while k <= len do
			local b = byte(l, k)
			if b == 32 then
				w = w + 1
			elseif b == 9 then
				w = w + tabstop - (w % tabstop)
			else
				break
			end
			k = k + 1
		end
		ind[i] = k > len and -1 or w
	end
	return ind
end

---@return table root
function M.indent(buf)
	local tick = api.nvim_buf_get_changedtick(buf)
	local c = indent_cache[buf]
	if c and c.tick == tick then
		return c.root
	end
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	local ts = vim.bo[buf].tabstop
	local root = M.indent_tree(M.indent_widths(lines, ts > 0 and ts or 8), #lines)
	indent_cache[buf] = { tick = tick, root = root }
	return root
end

function M.forget(buf)
	indent_cache[buf] = nil
end

----------------------------------------------------------------------------------------

--- The first model in `order` that has scopes for the buffer.
---@return table|nil root, string|nil name
function M.get(buf, lo, hi, order)
	for _, name in ipairs(order) do
		local root
		if name == "outline" then
			root = M.outline(buf)
		elseif name == "folds" then
			root = M.folds(buf, lo, hi)
		elseif name == "indent" then
			root = M.indent(buf)
		end
		if root and root.c[1] then
			return root, name
		end
	end
end

return M

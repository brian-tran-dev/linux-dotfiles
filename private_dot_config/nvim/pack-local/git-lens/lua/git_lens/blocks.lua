-- Finds function/class/method blocks with treesitter, limited to a line range.
local M = {}

-- Named definitions across common grammars.
local NAMED = {
	function_declaration = true, -- js/ts/go/lua
	function_definition = true, -- c/cpp/python/php/bash (lua: anonymous, handled below)
	function_item = true, -- rust
	method_definition = true, -- js/ts
	method_declaration = true, -- java/go/php
	constructor_declaration = true, -- java
	class_declaration = true, -- js/ts/java/php
	abstract_class_declaration = true, -- ts
	class_definition = true, -- python
	class_specifier = true, -- cpp
	struct_specifier = true, -- c/cpp
	interface_declaration = true, -- ts/java
	enum_declaration = true, -- java/ts
	struct_item = true, -- rust
	enum_item = true,
	trait_item = true,
	impl_item = true,
	mod_item = true,
	type_declaration = true, -- go
	decorated_definition = true, -- python (decorators included)
	method = true, -- ruby
	singleton_method = true,
	class = true,
	module = true,
}

-- Anonymous functions count only when bound to a name.
local ANON = {
	arrow_function = true,
	function_expression = true,
	["function"] = true,
}
local BINDERS = {
	variable_declarator = true,
	assignment_expression = true,
	pair = true,
	public_field_definition = true,
	field_definition = true,
	-- lua
	assignment_statement = true,
	variable_declaration = true,
	field = true,
	expression_list = true,
}

--- True when `node` is a function/class/method block (the header candidates).
---@param node TSNode
---@param lang string
local function is_block(node, lang)
	local t = node:type()
	if lang == "lua" and t == "function_definition" then
		local p = node:parent()
		return p ~= nil and BINDERS[p:type()] == true
	end
	if NAMED[t] then
		-- python: the decorated_definition wraps the function; don't count both.
		local p = node:parent()
		if p and p:type() == "decorated_definition" then
			return false
		end
		return true
	end
	if ANON[t] then
		local p = node:parent()
		return p ~= nil and BINDERS[p:type()] == true
	end
	return false
end

M.is_block = is_block

--- Add blocks starting inside [top, bot] under `node` to `out`.
--- Children are in document order, so their end rows never decrease: a binary
--- search finds the first one reaching `top` and the scan stops after `bot`.
--- Single-line nodes are skipped (they cannot contain a multi-line block).
--- Visits blocks in the same pre-order as a full walk, so the result is identical.
---@param node TSNode
local function walk(node, top, bot, lang, out)
	local n = node:child_count()
	local lo, hi = 0, n
	while lo < hi do
		local mid = math.floor((lo + hi) / 2)
		local _, _, er = node:child(mid):range()
		if er < top then
			lo = mid + 1
		else
			hi = mid
		end
	end
	for i = lo, n - 1 do
		local child = node:child(i) --[[@as TSNode]]
		local sr, _, er = child:range()
		if sr > bot then
			break
		end
		if er > sr then
			if sr >= top and out[sr] == nil and is_block(child, lang) then
				out[sr] = er
			end
			walk(child, top, bot, lang, out)
		end
	end
end

--- Blocks whose first line is inside any of the ranges (0-based, inclusive).
---@param buf integer
---@param ranges integer[][] list of { top, bot }
---@return table<integer, integer> map start_row -> end_row (0-based)
function M.find_ranges(buf, ranges)
	local out = {}
	local parser = vim.treesitter.get_parser(buf, nil, { error = false })
	if not parser then
		return out
	end
	local lang = parser:lang()
	local trees = parser:parse()
	local tree = trees and trees[1]
	if not tree then
		return out
	end
	local root = tree:root()
	for _, r in ipairs(ranges) do
		if r[1] <= r[2] then
			walk(root, r[1], r[2], lang, out)
		end
	end
	return out
end

--- Blocks whose first line is inside [top, bot] (0-based, inclusive).
---@param buf integer
---@param top integer
---@param bot integer
---@return table<integer, integer> map start_row -> end_row (0-based)
function M.find(buf, top, bot)
	return M.find_ranges(buf, { { top, bot } })
end

return M

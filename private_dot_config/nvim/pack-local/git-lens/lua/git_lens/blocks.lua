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

--- Blocks whose first line is inside [top, bot] (0-based, inclusive).
---@param buf integer
---@param top integer
---@param bot integer
---@return table<integer, integer> map start_row -> end_row (0-based)
function M.find(buf, top, bot)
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

	local function visit(node)
		for child in node:iter_children() do
			local sr, _, er, _ = child:range()
			if er >= top and sr <= bot then
				if er > sr and sr >= top and is_block(child, lang) and out[sr] == nil then
					out[sr] = er
				end
				visit(child)
			end
		end
	end
	visit(tree:root())
	return out
end

return M

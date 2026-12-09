-- <leader>fg: search the text of the files in the tree, both sides of each diff
-- (specs/search.md). Pure functions; session.lua loads the files and runs the picker.
local single = require("diff_view.single")

local M = {}

--- Smart case like ripgrep's --smart-case: ignore case unless the query has an
--- uppercase letter (in regex mode, escapes such as \S or \W do not count).
---@param query string
---@param regex boolean
---@return boolean
function M.ignore_case(query, regex)
	local q = regex and query:gsub("\\.", "") or query
	return not q:find("%u")
end

-- Literal in ripgrep's regex syntax, special in Vim's very magic mode.
local VERY_MAGIC_ONLY = { ["="] = true, ["@"] = true, ["%"] = true, ["<"] = true, [">"] = true, ["&"] = true, ["~"] = true }
local LAZY = { ["*"] = "{-}", ["+"] = "{-1,}", ["?"] = "{-0,1}" }

--- A ripgrep-style regex (what `<leader>fg` takes everywhere else) as a Vim
--- very-magic pattern: `=@%<>&~` made literal, `(?:` → `%(`, lazy quantifiers,
--- `\b` → word boundary. Character classes are copied as they are.
---@param re string
---@return string
function M.translate(re)
	local out, i, n, in_class = {}, 1, #re, false
	while i <= n do
		local c = re:sub(i, i)
		local nx = re:sub(i + 1, i + 1)
		if c == "\\" then
			if nx == "" then
				out[#out + 1] = "\\\\"
				i = i + 1
			elseif not in_class and nx == "b" then
				out[#out + 1] = "%(<|>)"
				i = i + 2
			else
				out[#out + 1] = c .. nx
				i = i + 2
			end
		elseif in_class then
			if c == "]" then
				in_class = false
			end
			out[#out + 1] = c
			i = i + 1
		elseif c == "[" then
			in_class = true
			out[#out + 1] = c
			i = i + 1
			-- a leading "^" and a "]" right after the bracket belong to the class
			if re:sub(i, i) == "^" then
				out[#out + 1] = "^"
				i = i + 1
			end
			if re:sub(i, i) == "]" then
				out[#out + 1] = "]"
				i = i + 1
			end
		elseif c == "(" and re:sub(i + 1, i + 2) == "?:" then
			out[#out + 1] = "%("
			i = i + 3
		elseif LAZY[c] and nx == "?" then
			out[#out + 1] = LAZY[c]
			i = i + 2
		elseif VERY_MAGIC_ONLY[c] then
			out[#out + 1] = "\\" .. c
			i = i + 1
		else
			out[#out + 1] = c
			i = i + 1
		end
	end
	return table.concat(out)
end

--- The Vim pattern for `query`: a regex (translated) or a literal string, with
--- smart case.
---@param query string
---@param regex boolean
---@return string
function M.pattern(query, regex)
	local case = M.ignore_case(query, regex) and "\\c" or "\\C"
	if regex then
		return case .. "\\v" .. M.translate(query)
	end
	return case .. "\\V" .. query:gsub("\\", "\\\\")
end

--- One file's searchable rows, in the order the single view shows them: every
--- line of the new side plus the deleted lines of the old side, each line once.
---@param old_lines string[]
---@param new_lines string[]
---@param hunks integer[][] { old_start, old_count, new_start, new_count }
---@return { lines: string[], side: integer[], old: (integer|nil)[], new: (integer|nil)[] }
---   side: 0 unchanged, 1 deleted (old line number), 2 added (new line number)
function M.rows(old_lines, new_lines, hunks)
	local c = single.compose(old_lines, new_lines, hunks)
	return { lines = c.lines, side = c.side, old = c.old, new = c.new }
end

--- Lines of `files` matching `pat` (a Vim pattern), in file then row order.
---@param files { rows: table }[]
---@param pat string
---@param max integer stop after this many matching lines
---@return table[]|nil matches  { fi, row, side, lnum, col (0-based byte), positions (1-based bytes) }
---@return string|nil err  invalid pattern
---@return boolean|nil capped  more lines matched than `max`
function M.find(files, pat, max)
	local out = {}
	for fi, f in ipairs(files) do
		local ok, res = pcall(vim.fn.matchstrlist, f.rows.lines, pat)
		if not ok then
			return nil, tostring(res)
		end
		local last
		for _, m in ipairs(res) do
			local row = m.idx + 1
			if not last or last.row ~= row then
				if #out >= max then
					return out, nil, true
				end
				local s = f.rows.side[row]
				last = {
					fi = fi,
					row = row,
					side = s,
					lnum = s == 1 and f.rows.old[row] or f.rows.new[row],
					col = m.byteidx,
					positions = {},
				}
				out[#out + 1] = last
			end
			for b = m.byteidx + 1, m.byteidx + #m.text do
				last.positions[#last.positions + 1] = b
			end
		end
	end
	return out
end

return M

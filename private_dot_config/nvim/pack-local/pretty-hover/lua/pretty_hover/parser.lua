-- Converts doxygen / JSDoc style hover text into markdown.
--
-- convert(text, cfg, ft) -> {
--   lines     = string[],                         -- markdown lines
--   hl        = { line, col_end, group }[],       -- 0-based line, byte end (-1 = whole line)
--   one_liner = boolean,                          -- result was a single fenced line
-- }
local M = {}

---@param w string
---@return string
local function strip_emphasis(w)
	w = w:gsub("^[%*_]+", "")
	w = w:gsub("[%*_]+$", "")
	return w
end

--- Return the tag name (without `@`/`\`) and the suffix (`[in]`, `{lua}`) of a word.
---@param word string|nil
---@return string|nil name, string|nil rest
function M.tag_of(word)
	if type(word) ~= "string" then
		return nil
	end
	-- Accepts `@param`, `\param`, `*@param*` (ts_ls) and `@*param*` (lua_ls).
	local body = strip_emphasis(word):match("^[\\@][%*_]*(.*)$")
	if not body then
		return nil
	end
	local name, rest = body:match("^([%a][%w_]*)(.*)$")
	return name, rest
end

--- Build a tag -> handler lookup from the config.
---@param cfg table
local function build_tagmap(cfg)
	local map = {}
	local function put(tags, value)
		for _, t in ipairs(tags) do
			map[t] = value
		end
	end
	put(cfg.header.tags, { kind = "header" })
	put(cfg.line.tags, { kind = "brief" })
	put(cfg.listing.tags, { kind = "listing" })
	put(cfg.return_statement, { kind = "return" })
	put(cfg.code.start, { kind = "code" })
	put(cfg.code.ending, { kind = "endcode" })
	for title, tags in pairs(cfg.group.tags) do
		put(tags, { kind = "group", title = title })
	end
	for group, spec in pairs(cfg.hl) do
		put(spec.tags, { kind = "hl", group = group, line = spec.line })
	end
	local refs = {}
	for _, t in ipairs(cfg.references.tags) do
		refs[t] = true
	end
	return map, refs
end

---@param line string
---@param state table
---@return string|nil line (nil = drop the line)
local function preprocess(line, state)
	if line:find("^%s+[%*_]*[\\@]") then
		line = line:gsub("^%s+", "")
	end
	line = line:gsub("\\`", "`")
	line = line:gsub("&nbsp;", " ")
	line = line:gsub("^(%s*)\\%-%s*", "%1- ")
	if line:find("^```text%s*$") then
		state.text_fence = true
		return ""
	end
	if state.text_fence and line:find("^```%s*$") then
		state.text_fence = false
		return ""
	end
	return line
end

---@param words string[]
---@param refs table<string, boolean>
---@param cfg table
---@return string[]
local function apply_references(words, refs, cfg)
	if #words == 0 then
		return words
	end
	local bold = words[1]:sub(1, 2) == "**" and words[#words]:sub(-2) == "**"
	local marker = bold and cfg.references.styler[2] or cfg.references.styler[1]
	local out, i = {}, 1
	while i <= #words do
		local w = words[i]
		local paren = w:sub(1, 1) == "(" and "(" or ""
		local name = M.tag_of(paren ~= "" and w:sub(2) or w)
		if name and refs[name] and words[i + 1] then
			local core, punct = words[i + 1]:match("^(.-)([%.,;:!?%)]*)$")
			if core == "" then
				core, punct = words[i + 1], ""
			end
			out[#out + 1] = paren .. marker .. core .. marker .. punct
			i = i + 2
		else
			out[#out + 1] = w
			i = i + 1
		end
	end
	return out
end

---@param line string
---@return string
local function unescape(line)
	line = line:gsub("\\%*", "*")
	-- HTML links (escaped or not): <a href="url">text</a> -> [text](url)
	line = line:gsub('\\?<a%s+href="([^"]*)"%s*\\?>(.-)\\?</a\\?>', "[%2](%1)")
	line = line:gsub("\\(<%w+)", "%1")
	line = line:gsub("\\(</%w+)", "%1")
	return line
end

--- Transform one input line, appending results to `out`.
local function transform(line, ctx)
	local state, cfg, out = ctx.state, ctx.cfg, ctx.out

	line = preprocess(line, state)
	-- Tags and references always contain `@` or `\`; most prose lines have neither,
	-- so skip tag detection for them (same output, much faster on long docs).
	local maybe_tag = line:find("[@\\]") ~= nil

	-- Inside a fenced code block: pass through untouched.
	if state.in_code then
		if line:find("^%s*```") then
			state.in_code = false
			out[#out + 1] = line
			return
		end
		local name = maybe_tag and M.tag_of(line:match("^%s*(%S+)"))
		local entry = name and ctx.tagmap[name]
		if not (entry and entry.kind == "endcode") then
			out[#out + 1] = line
			return
		end
	elseif line:find("^%s*```") then
		state.in_code = true
		out[#out + 1] = line
		return
	end

	local indent = line:match("^%s*")
	local words = {}
	for w in line:gmatch("%S+") do
		words[#words + 1] = w
	end
	local el = words[1]
	local name, rest
	if maybe_tag then
		name, rest = M.tag_of(el)
	end
	local entry = name and ctx.tagmap[name] or nil
	local hl
	local empty_after = false

	if entry and entry.kind == "hl" then
		words[1] = name:upper()
		hl = { group = entry.group, len = entry.line and -1 or #words[1] }
	end

	-- Finish a pending @brief: either bold this line or separate it.
	if state.brief and el and not el:sub(1, 2):find("[\\@]") then
		if state.brief == "continue" then
			out[#out + 1] = ""
		elseif state.brief == "start" then
			words[1] = cfg.line.styler .. words[1]
			words[#words] = words[#words] .. cfg.line.styler
		end
		state.brief = nil
	end

	if entry then
		local kind = entry.kind
		if kind == "header" then
			words[1] = cfg.header.styler
			empty_after = true
		elseif kind == "brief" then
			table.remove(words, 1)
			if #words == 0 then
				state.brief = "start"
			else
				words[1] = cfg.line.styler .. words[1]
				words[#words] = words[#words] .. cfg.line.styler
				state.brief = "continue"
			end
		elseif kind == "listing" then
			words[1] = cfg.listing.styler
		elseif kind == "return" then
			out[#out + 1] = ""
			words[1] = "**Return**"
		elseif kind == "code" then
			local lang = (rest or ""):match("{%.?([%w_+-]+)}") or ctx.ft or ""
			out[#out + 1] = "```" .. lang
			state.in_code = true
			table.remove(words, 1)
			if #words == 0 then
				return
			end
		elseif kind == "endcode" then
			out[#out + 1] = "```"
			state.in_code = false
			table.remove(words, 1)
			if #words == 0 then
				return
			end
		elseif kind == "group" and words[2] then
			local param = words[2]:gsub("^`(.*)`$", "%1")
			table.remove(words, 1)
			words[1] = cfg.group.styler .. param .. cfg.group.styler
			if not state.groups_seen[entry.title] then
				state.groups_seen[entry.title] = true
				out[#out + 1] = "---"
				out[#out + 1] = "**" .. entry.title .. "**"
			end
		end
	elseif words[1] == "<hr>" or words[1] == "<hr/>" then
		out[#out + 1] = "---"
		table.remove(words, 1)
		if #words == 0 then
			return
		end
	end

	if maybe_tag then
		words = apply_references(words, ctx.refs, cfg)
	end
	local text = (#words > 0 and indent or "") .. table.concat(words, " ")
	-- Every unescape pattern needs a `\` or `<`.
	if text:find("[\\<]") then
		text = unescape(text)
	end
	out[#out + 1] = text
	if hl then
		ctx.hl[#ctx.hl + 1] = { line = #out - 1, col_end = hl.len, group = hl.group }
	end
	if empty_after then
		out[#out + 1] = ""
	end
end

--- Split string/list input into lines.
---@param text string|string[]
---@return string[]
local function to_lines(text)
	local lines = {}
	local items = type(text) == "string" and { text } or text
	for _, item in ipairs(items) do
		if type(item) == "string" then
			for _, l in ipairs(vim.split(item, "\n", { plain = true })) do
				lines[#lines + 1] = l
			end
		end
	end
	return lines
end

---@param text string|string[]|nil
---@param cfg table
---@param ft? string filetype used for `@code` blocks without a language
function M.convert(text, cfg, ft)
	local result = { lines = {}, hl = {}, one_liner = false }
	if text == nil or text == "" or (type(text) == "table" and vim.tbl_isempty(text)) then
		return result
	end

	local lines = to_lines(text)
	if lines[#lines] == "" then
		table.remove(lines)
	end
	if #lines == 0 then
		return result
	end

	local tagmap, refs = build_tagmap(cfg)
	local ctx = {
		cfg = cfg,
		ft = ft,
		tagmap = tagmap,
		refs = refs,
		out = result.lines,
		hl = result.hl,
		state = { groups_seen = {}, in_code = false, text_fence = false },
	}
	for _, line in ipairs(lines) do
		transform(line, ctx)
	end

	local out = result.lines
	if #out == 3 and out[1]:find("^```") and out[3] == "```" then
		result.lines = { out[2] }
		result.one_liner = true
		result.hl = {}
	end
	return result
end

return M

-- Treesitter tuning for markdown buffers. Global (queries are per language), set up once
-- by setup() and independent of md-render being enabled or attached.
--
-- 1. Highlights without `conceal_lines`. With a query using it and conceallevel >= 2,
--    Neovim 0.12's highlighter does work proportional to the buffer on every change
--    (typing 40 characters in a 5,000-line file: ~1.9 s instead of ~10 ms). Fence
--    delimiters and the language name stay concealed (`conceal`); only whole-line
--    hiding goes, so fence lines stay visible and show md-render's language label.
--
-- 2. Code blocks never wait for tree-sitter's query compiler. The first time a language
--    is highlighted in a session, its queries are compiled on the main thread (cpp
--    ~270 ms, javascript ~85 ms ...); a file with blocks in many languages froze for
--    most of a second on open. The fenced-code-block injection gets a predicate that
--    lets the block through only when its language is "ready"; otherwise the language
--    is queued and the block stays plain. Queries are compiled one per step, only after
--    IDLE_MS without a key press; when a language is ready, the buffers waiting for it
--    are re-injected.
local api = vim.api
local uv = vim.uv
local byte = string.byte

local M = {}

local PRED = "md-render-ready?"
local IDLE_MS = 100
-- queries compiled for a language injected into a highlighted buffer: highlights by the
-- highlighter, injections by the child LanguageTree, folds by vim.treesitter.foldexpr()
-- (_fold.lua walks every tree, injected ones included)
local QUERIES = { "highlights", "injections", "folds" }

----------------------------------------------------------------------------------------
-- Query text
----------------------------------------------------------------------------------------

--- Paren groups { open, close } and captures { start, stop, depth } of a query text,
--- outside comments and strings. `ok` is false when the parens do not balance.
local function lex(text)
	local groups, caps, stack = {}, {}, {}
	local ok = true
	local i, n = 1, #text
	while i <= n do
		local c = byte(text, i)
		if c == 59 then -- ; comment
			i = (text:find("\n", i, true) or n) + 1
		elseif c == 34 then -- "string" with \ escapes
			i = i + 1
			while i <= n and byte(text, i) ~= 34 do
				i = i + (byte(text, i) == 92 and 2 or 1)
			end
			i = i + 1
		elseif c == 40 then
			stack[#stack + 1] = i
			i = i + 1
		elseif c == 41 then
			local open = table.remove(stack)
			if open then
				groups[#groups + 1] = { open, i }
			else
				ok = false
			end
			i = i + 1
		elseif c == 64 then -- @capture
			local s, e = text:find("^@[%w_%.%-]+", i)
			if s then
				caps[#caps + 1] = { s, e, #stack }
				i = e + 1
			else
				i = i + 1
			end
		else
			i = i + 1
		end
	end
	return groups, caps, ok and #stack == 0
end

--- Apply edits { start, stop, replacement } (non-overlapping) to text.
local function splice(text, edits)
	table.sort(edits, function(a, b)
		return a[1] > b[1]
	end)
	for _, e in ipairs(edits) do
		text = text:sub(1, e[1] - 1) .. e[3] .. text:sub(e[2] + 1)
	end
	return text
end

--- Remove every `(#set! conceal_lines "...")` (also with a capture argument).
function M.strip_conceal_lines(text)
	local groups, _, ok = lex(text)
	if not ok then
		return nil
	end
	local edits = {}
	for _, g in ipairs(groups) do
		local s = text:sub(g[1], g[2])
		if s:match('^%(%s*#set!%s+conceal_lines[%s"%)]') or s:match('^%(%s*#set!%s+@[%w_%.%-]+%s+conceal_lines[%s"%)]') then
			edits[#edits + 1] = { g[1], g[2], "" }
		end
	end
	if #edits == 0 then
		return nil
	end
	return splice(text, edits)
end

--- Add `(#md-render-ready? @injection.language)` after every `@injection.language`
--- capture of a node (a capture right after `)` / `]`, inside a pattern).
function M.add_ready_predicate(text)
	local _, caps, ok = lex(text)
	if not ok then
		return nil
	end
	local edits = {}
	for _, c in ipairs(caps) do
		if text:sub(c[1], c[2]) == "@injection.language" and c[3] >= 1 then
			local p = c[1] - 1
			while p > 0 and text:sub(p, p):match("%s") do
				p = p - 1
			end
			if text:sub(p, p):match("[%?%*%+]") then -- quantifier
				p = p - 1
			end
			if text:sub(p, p):match("[%)%]]") then
				edits[#edits + 1] = { c[2] + 1, c[2], " (#" .. PRED .. " @injection.language)" }
			end
		end
	end
	if #edits == 0 then
		return nil
	end
	return splice(text, edits)
end

local installed = {} ---@type table<string, string> query name -> text we set

--- Replace markdown's `name` query by a transformed copy of what Neovim would load.
--- Nothing happens when the files or the expected pattern are missing.
local function override(name, transform)
	local files = vim.treesitter.query.get_files("markdown", name)
	if #files == 0 then
		return false
	end
	local parts = {}
	for _, f in ipairs(files) do
		local fh = io.open(f, "rb")
		if not fh then
			return false
		end
		parts[#parts + 1] = fh:read("*a") or ""
		fh:close()
	end
	-- get_files() already resolved `; inherits` / `; extends`, and Neovim concatenates the
	-- files the same way. A leading blank line stops query.get() from reading modelines in
	-- our text and pulling the inherited files in a second time.
	local text = transform(table.concat(parts, ""))
	if not text then
		return false
	end
	text = "\n" .. text
	if installed[name] ~= text then
		installed[name] = text
		vim.treesitter.query.set("markdown", name, text)
	end
	return true
end

----------------------------------------------------------------------------------------
-- Language preparation
----------------------------------------------------------------------------------------

local ready = {} ---@type table<string, true> compiled, and so are its literal injections
local compiled = {} ---@type table<string, true> queries compiled by us this session
local progress = {} ---@type table<string, integer> next QUERIES index to compile
local queue = {} ---@type string[] languages to prepare, in order (no duplicates)
local waiting = {} ---@type table<string, table<integer, true>> lang -> buffers to refresh
local timer
local last_key = 0
local step

-- Info strings are buffer text: memoized resolution is bounded.
local RESOLVE_MAX = 256
local resolved, resolved_size = {}, 0

local function has_parser(lang)
	return #api.nvim_get_runtime_file("parser/" .. lang .. ".*", false) > 0
end

--- Parser name for an injection language name, resolved like Neovim does for injections
--- (languagetree.lua resolve_lang): the name itself, else the filetype mapping.
local function resolve(alias)
	local hit = resolved[alias]
	if hit ~= nil then
		return hit or nil
	end
	local name = alias:gsub("%s+", ""):lower():gsub("%-", "_")
	local lang = false
	if name:match("[%w_]+") == name then
		if has_parser(name) then
			lang = name
		else
			local ft = vim.treesitter.language.get_lang(name)
			if ft and has_parser(ft) then
				lang = ft
			end
		end
	end
	if resolved_size >= RESOLVE_MAX then
		resolved, resolved_size = {}, 0
	end
	resolved[alias], resolved_size = lang, resolved_size + 1
	return lang or nil
end

local function push(lang, front)
	for i, l in ipairs(queue) do
		if l == lang then
			if not front then
				return
			end
			table.remove(queue, i)
			break
		end
	end
	if front then
		table.insert(queue, 1, lang)
	else
		queue[#queue + 1] = lang
	end
end

local function arm(delay)
	timer = timer or uv.new_timer()
	timer:stop()
	timer:start(delay, 0, function()
		vim.schedule(step)
	end)
end

--- Languages `lang`'s injections query names literally (`#set! injection.language "x"`):
--- injected without passing our predicate, so they must be compiled first.
local function literal_deps(lang)
	local deps = {}
	local ok, q = pcall(vim.treesitter.query.get, lang, "injections")
	if ok and q then
		for _, pats in pairs(q.info.patterns) do
			for _, p in ipairs(pats) do
				if p[1] == "set!" and p[2] == "injection.language" and type(p[3]) == "string" then
					local dep = resolve(p[3])
					if dep and dep ~= lang then
						deps[#deps + 1] = dep
					end
				end
			end
		end
	end
	return deps
end

--- Re-run injections in buffers that skipped `lang`, now that it is ready.
local function refresh(lang)
	local bufs = waiting[lang]
	waiting[lang] = nil
	for buf in pairs(bufs or {}) do
		local hl = api.nvim_buf_is_loaded(buf) and vim.treesitter.highlighter.active[buf]
		if hl then
			local parser = hl.tree -- the highlighter's own LanguageTree (get_parser could create one)
			if parser then
				-- Keeps the trees (the re-parse is incremental and finds no change) but makes
				-- the next parse, from the redraw below, recompute injections.
				parser:invalidate()
				pcall(api.nvim__redraw, { buf = buf, valid = false, flush = false })
			end
		end
	end
end

--- Compile the next query of `lang` (loading its parser first). True when all are done.
--- One query per step: the longest a key press can wait is one query compile.
local function compile_next(lang)
	local i = progress[lang] or 0
	if i == 0 then
		local ok, loaded = pcall(vim.treesitter.language.add, lang)
		if not (ok and loaded) then
			progress[lang] = #QUERIES + 1 -- Neovim skips it as well
			return true
		end
		i = 1
	end
	pcall(vim.treesitter.query.get, lang, QUERIES[i]) -- memoized by Neovim
	progress[lang] = i + 1
	return i >= #QUERIES
end

--- One preparation step, only after IDLE_MS without input.
function step()
	if #queue == 0 then
		return
	end
	local idle = (uv.hrtime() - last_key) / 1e6
	if idle < IDLE_MS then
		return arm(math.ceil(IDLE_MS - idle))
	end
	local lang = table.remove(queue, 1)
	if not compiled[lang] then
		if not compile_next(lang) then
			table.insert(queue, 1, lang)
			return arm(1)
		end
		compiled[lang] = true
	end
	local missing = {}
	for _, dep in ipairs(literal_deps(lang)) do
		if not compiled[dep] then
			missing[#missing + 1] = dep
		end
	end
	if #missing > 0 then
		-- dependencies first (one per step as well), then this language again
		push(lang, true)
		for i = #missing, 1, -1 do
			push(missing[i], true)
		end
	else
		ready[lang] = true
		refresh(lang)
	end
	if #queue > 0 then
		arm(1) -- next step in a later loop iteration, so pending input comes first
	end
end

--- `(#md-render-ready? @capture)` / `(#md-render-ready? "lang")`: true when the language
--- is ready (or has no parser: Neovim skips it anyway); else queue it and skip the block.
--- Only buffers with an active highlighter are deferred: that is where the compile would
--- block a redraw, and where the block is re-injected later.
local function predicate(match, _, source, pred)
	if type(source) ~= "number" or not vim.treesitter.highlighter.active[source] then
		return true
	end
	local arg, name = pred[2], nil
	if type(arg) == "number" then
		local nodes = match[arg]
		local node = nodes and nodes[#nodes]
		if not node then
			return true
		end
		name = vim.treesitter.get_node_text(node, source)
	elseif type(arg) == "string" then
		name = arg
	else
		return true
	end
	local lang = resolve(name)
	if not lang or ready[lang] then
		return true
	end
	local w = waiting[lang]
	if not w then
		w = {}
		waiting[lang] = w
	end
	w[source] = true
	push(lang)
	if not (timer and timer:is_active()) then
		arm(IDLE_MS)
	end
	return false
end

----------------------------------------------------------------------------------------

local key_ns = api.nvim_create_namespace("md_render_keys")

--- Install the predicate and the query overrides (idempotent, ~0.1 ms).
function M.setup()
	if #api.nvim_get_runtime_file("parser/markdown.*", false) == 0 then
		return
	end
	vim.treesitter.query.add_predicate(PRED, predicate, { force = true })
	vim.on_key(function()
		last_key = uv.hrtime()
	end, key_ns)
	override("highlights", M.strip_conceal_lines)
	override("injections", M.add_ready_predicate)
end

--- Internal state (tests).
function M._state()
	return { ready = ready, compiled = compiled, queue = queue, waiting = waiting }
end

return M

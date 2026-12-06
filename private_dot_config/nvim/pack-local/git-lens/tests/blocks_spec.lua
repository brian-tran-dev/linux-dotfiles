-- Run: XDG_CACHE_HOME=$(mktemp -d) nvim --clean --headless -l pack-local/git-lens/tests/blocks_spec.lua
-- Block search: the binary-search walk and the per-window scroll coverage give the
-- same headers as the previous full walk (C and Lua, bundled parsers).
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local check = H.check
local api = vim.api
local blocks = require("git_lens.blocks")
vim.o.lines, vim.o.columns = 40, 120

-- Reference: the full walk git-lens used before (every child of every intersecting node).
local function old_find(buf, top, bot)
	local out = {}
	local parser = vim.treesitter.get_parser(buf, nil, { error = false })
	if not parser then
		return out
	end
	local lang = parser:lang()
	local tree = parser:parse()[1]
	local function visit(node)
		for child in node:iter_children() do
			local sr, _, er, _ = child:range()
			if er >= top and sr <= bot then
				if er > sr and sr >= top and blocks.is_block(child, lang) and out[sr] == nil then
					out[sr] = er
				end
				visit(child)
			end
		end
	end
	visit(tree:root())
	return out
end

-- Generated C: top-level functions, structs nested in structs and in function
-- bodies, functions inside #if blocks, one-line functions, multi-line macros
-- and a syntax error (ERROR nodes).
local function gen_c(n)
	local out = { "#include <stdio.h>", "" }
	for i = 1, n do
		local k = i % 7
		if k == 0 then
			vim.list_extend(out, { "#ifdef FEATURE_" .. i, ("static int g%d(void) {"):format(i), "  return " .. i .. ";", "}",
				"#endif" })
		elseif k == 1 then
			vim.list_extend(out, { ("struct s%d {"):format(i), "  int a;", "  struct {", "    int b;", "  } inner;", "};" })
		elseif k == 2 then
			out[#out + 1] = ("int one%d(void) { return %d; }"):format(i, i)
		elseif k == 3 then
			vim.list_extend(out, { ("void f%d(int x) {"):format(i), "  struct local {", "    int y;", "  } v;", "  v.y = x;",
				"}" })
		elseif k == 4 then
			vim.list_extend(out, { ("#define M%d(x) \\"):format(i), "  ((x) + \\", "   1)" })
		elseif k == 5 and i % 3 == 0 then
			vim.list_extend(out, { ("int broken%d( {"):format(i), "  return ;;", "" })
		else
			vim.list_extend(out, { "/* comment */", ("int h%d(int a,"):format(i), "       int b)", "{", "  return a + b;", "}" })
		end
		out[#out + 1] = ""
	end
	return out
end

-- Generated Lua: module functions, nested local functions, table fields, anonymous callbacks.
local function gen_lua(n)
	local out = { "local M = {}" }
	for i = 1, n do
		vim.list_extend(out, {
			("function M.f%d(a)"):format(i),
			"  local function inner()",
			"    return a",
			"  end",
			"  return inner()",
			"end",
			("M.t%d = {"):format(i),
			"  run = function()",
			"    return " .. i,
			"  end,",
			"  one = function() return 1 end,",
			"}",
			("vim.schedule(function()"):format(i),
			"  print(" .. i .. ")",
			"end)",
		})
	end
	out[#out + 1] = "return M"
	return out
end

local function scratch(lines, ft)
	local b = api.nvim_create_buf(true, true)
	api.nvim_buf_set_lines(b, 0, -1, false, lines)
	vim.bo[b].filetype = ft
	return b
end

local sources = {
	{ "generated C", scratch(gen_c(400), "c") },
	{ "generated Lua", scratch(gen_lua(150), "lua") },
}
for _, f in ipairs(vim.fn.globpath(H.plugin_root, "lua/git_lens/*.lua", false, true)) do
	sources[#sources + 1] = { vim.fn.fnamemodify(f, ":t"), scratch(vim.fn.readfile(f), "lua") }
end
for _, f in ipairs(vim.fn.globpath(H.plugin_root, "tests/*.lua", false, true)) do
	sources[#sources + 1] = { "tests/" .. vim.fn.fnamemodify(f, ":t"), scratch(vim.fn.readfile(f), "lua") }
end

math.randomseed(99)
for _, src in ipairs(sources) do
	local name, b = src[1], src[2]
	local n = api.nvim_buf_line_count(b)
	local ranges = { { 0, n - 1 }, { 0, 0 }, { n - 1, n - 1 }, { n, n + 10 } }
	for _, h in ipairs({ 0, 5, 37, 120 }) do
		for t = 0, n - 1, 13 do
			ranges[#ranges + 1] = { t, t + h }
		end
	end
	for _ = 1, 50 do
		local a, z = math.random(0, n - 1), math.random(0, n - 1)
		ranges[#ranges + 1] = { math.min(a, z), math.max(a, z) }
	end
	local bad, found_any
	for _, r in ipairs(ranges) do
		local want, got = old_find(b, r[1], r[2]), blocks.find(b, r[1], r[2])
		found_any = found_any or next(want) ~= nil
		if not vim.deep_equal(want, got) then
			bad = { range = r, want = want, got = got }
			break
		end
		-- Split ranges (what scroll coverage asks for) give the same union.
		local mid = math.floor((r[1] + r[2]) / 2)
		local split = blocks.find_ranges(b, { { r[1], mid }, { mid + 1, r[2] } })
		if not vim.deep_equal(want, split) then
			bad = { range = r, split = true, want = want, got = split }
			break
		end
	end
	check(("%s: binary search == full walk on %d ranges"):format(name, #ranges), bad == nil and found_any, bad)
end

-- Timing (informational): a window-sized range in the middle of the C file.
do
	local b = sources[1][2]
	local n = api.nvim_buf_line_count(b)
	local top = math.floor(n / 2)
	local function time(f)
		local t0 = vim.uv.hrtime()
		for _ = 1, 50 do
			f(b, top, top + 120)
		end
		return (vim.uv.hrtime() - t0) / 50 / 1e6
	end
	print(("info %d-line C file, 120-row range: full walk %.3f ms, binary search %.3f ms"):format(n, time(old_find),
		time(blocks.find)))
end

-- Scroll coverage through the plugin: headers after scrolling equal the full walk
-- over every range the window showed.
local repo = H.new_repo()
vim.fn.writefile(gen_c(300), repo .. "/big.c")
H.commit(repo, "c file", "Alice", os.time() - 86400)
local lens = require("git_lens")
lens.setup({ debounce_ms = 20 })
vim.cmd("edit " .. vim.fn.fnameescape(repo .. "/big.c"))
local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
check("C file blamed", vim.wait(5000, function()
	local st = lens._debug(buf).state
	return st and st.blame ~= nil and st.tick == api.nvim_buf_get_changedtick(buf)
end, 5))
local n = api.nvim_buf_line_count(buf)
local want, shown = {}, {}
local function scroll(top)
	api.nvim_win_call(win, function()
		vim.fn.winrestview({ topline = top, lnum = top })
	end)
	lens._internal.render_blocks(buf, win)
	lens._internal.render_current(buf, win)
	local w0, w1 = vim.fn.line("w0", win) - 1, vim.fn.line("w$", win) - 1
	local pad = math.floor((w1 - w0 + 1) * lens.config.margin)
	for sr, er in pairs(old_find(buf, math.max(0, w0 - pad), math.min(n - 1, w1 + pad))) do
		want[sr] = er
	end
	shown[#shown + 1] = w0
end
for t = 1, 200, 3 do
	scroll(t)
end
scroll(math.floor(n / 2))
for t = math.floor(n / 2), math.floor(n / 2) - 120, -7 do
	scroll(t)
end
scroll(n - 10)
scroll(1)
local st = lens._debug(buf).state
check("scroll coverage == full walk over shown ranges", vim.deep_equal(st.blocks, want) and next(want) ~= nil,
	{ got = st.blocks, want = want })
local rows, dup = {}, false
for _, m in ipairs(lens._debug(buf).blocks) do
	dup = dup or rows[m.row] ~= nil
	rows[m.row] = true
end
local expect_rows = {}
for sr in pairs(want) do
	if sr ~= st.cur_row then
		expect_rows[sr] = true
	end
end
check("one header per block, none missing", not dup and vim.deep_equal(rows, expect_rows))

H.finish({ repo })

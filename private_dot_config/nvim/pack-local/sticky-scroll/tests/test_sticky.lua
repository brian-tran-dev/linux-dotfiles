-- Headless tests: nvim --clean --headless -l pack-local/sticky-scroll/tests/test_sticky.lua
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local root = vim.fn.fnamemodify(here, ":h")
vim.opt.runtimepath:append(root)
vim.o.termguicolors = true
-- no columns/lines here: headless keeps an 80x24 grid, and redrawing with other
-- sizes crashes Neovim 0.12

local api = vim.api
local passed, failed = 0, 0
local test_no = 0
--- After every test: no float may be left tied to a closed window (Neovim 0.12 frees
--- memory twice when it draws one), and a full redraw must go through.
local function screen_sane()
	for _, w in ipairs(api.nvim_list_wins()) do
		local c = api.nvim_win_get_config(w)
		if c.relative == "win" and not api.nvim_win_is_valid(c.win) then
			error("float " .. w .. " tied to closed window " .. tostring(c.win))
		end
	end
	api.nvim__redraw({ flush = true })
end
--- SS_ONLY=3,7 runs only those tests (by number).
local function test(name, fn)
	test_no = test_no + 1
	if vim.env.SS_ONLY and not vim.tbl_contains(vim.split(vim.env.SS_ONLY, ","), tostring(test_no)) then
		return
	end
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		ok, err = xpcall(screen_sane, debug.traceback)
	end
	if ok then
		passed = passed + 1
	else
		failed = failed + 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(a, b, what)
	if not vim.deep_equal(a, b) then
		error(("%s: expected %s, got %s"):format(what or "value", vim.inspect(b), vim.inspect(a)), 2)
	end
end

local model = require("sticky_scroll.model")
local state = require("sticky_scroll.state")

----------------------------------------------------------------------------------------
-- Units
----------------------------------------------------------------------------------------

-- aerial's data module, faked: symbols as aerial keeps them
local fake_items
package.loaded["aerial.data"] = {
	get = function()
		return fake_items and { items = fake_items } or nil
	end,
}

local function sym(lnum, end_lnum, children, sel)
	return { lnum = lnum, end_lnum = end_lnum, children = children, selection_range = sel and { lnum = sel } or nil }
end

local function shape(el)
	local out = {}
	for _, c in ipairs(el.c) do
		out[#out + 1] = { c.s, c.e, shape(c) }
	end
	return out
end

test("outline: name line to range end, one-line children skipped, same-line child gives way", function()
	fake_items = {
		sym(10, 40, {
			sym(12, 12), -- one line: skipped
			sym(14, 30, { sym(16, 20) }, 15), -- name on line 15
			sym(10, 40, { sym(32, 38) }, 10), -- on its parent's name line: its children instead
		}, 10),
		sym(1, 5),
	}
	local r = model.outline(0)
	eq(shape(r), {
		{ 1, 5, {} },
		{ 10, 40, { { 15, 30, { { 16, 20, {} } } }, { 32, 38, {} } } },
	}, "tree")
	assert(model.outline(0) == r, "cached while aerial's items are the same table")
	fake_items = nil
	eq(model.outline(0), nil, "no symbols")
end)

test("indentation: a line with deeper lines after it, ending one past the last deeper line", function()
	local ind = model.indent_widths({
		"def a():", -- 1
		"    x = 1", -- 2
		"    if y:", -- 3
		"        z()", -- 4
		"", -- 5
		"    w()", -- 6
		"", -- 7
		"b = 2", -- 8
		"c:", -- 9
		"\tq", -- 10 (a tab)
	}, 4)
	eq(ind, { 0, 4, 4, 8, -1, 4, -1, 0, 0, 4 }, "widths (blank -1, tab to the next stop)")
	local r = model.indent_tree(ind, 10)
	eq(shape(r), { { 1, 7, { { 3, 5, {} } } }, { 9, 11, {} } }, "regions + 1, the last one past the end")
end)

test("syntax folds: treesitter's folds query, nested, only around the lines asked", function()
	vim.cmd("enew")
	local buf = api.nvim_get_current_buf()
	api.nvim_buf_set_lines(buf, 0, -1, false, {
		"local function a()", -- 1
		"  if x then", -- 2
		"    y()", -- 3
		"  end", -- 4
		"end", -- 5
		"local function b()", -- 6
		"  z()", -- 7
		"end", -- 8
	})
	vim.bo[buf].filetype = "lua"
	vim.treesitter.start(buf, "lua")
	local r = model.folds(buf, 3, 3)
	eq(shape(r), { { 1, 5, { { 2, 4, {} } } } }, "the scopes of line 3")
	vim.treesitter.stop(buf)
	eq(model.folds(buf, 3, 3), nil, "no treesitter highlighting: no parse started")
	vim.cmd("bwipeout!")
end)

local function tree(list)
	local function mk(t)
		local el = { s = t[1], e = t[2], c = {} }
		for _, ch in ipairs(t[3] or {}) do
			el.c[#el.c + 1] = mk(ch)
		end
		return el
	end
	local r = { c = {} }
	for _, t in ipairs(list) do
		r.c[#r.c + 1] = mk(t)
	end
	return r
end

test("candidates: VS Code's rules", function()
	local r = tree({
		{ 1, 2 }, -- two lines: never sticky
		{ 3, 50, { { 3, 40, { { 5, 30 } } }, { 10, 20 } } }, -- child on the parent's line: skipped (and its own)
		{ 60, 90 }, -- after the view
	})
	local c = state.candidates(r, 12, 55, 100)
	eq(c, { { s = 3, e = 49, d = 0 }, { s = 10, e = 19, d = 1 } }, "around 12..55")
	eq(#state.candidates(tree({ { 95, 101 } }), 96, 100, 100), 1, "one past the end of the buffer: allowed")
	eq(#state.candidates(tree({ { 95, 102 } }), 96, 100, 100), 0, "beyond: not")
	eq(
		#state.candidates(tree({ { 1, 10 }, { 20, 30 } }), 15, 18, 100),
		0,
		"ended above the view, the next starts below it"
	)
	eq(#state.candidates(tree({ { 1, 16 }, { 20, 30 } }), 15, 18, 100), 1, "the one the view is in")
end)

test("pick: a slot for a scope above it, until its last line passes the slot", function()
	-- rows: line l at row l - top
	local top = 20
	local function top_of(l)
		return l - top
	end
	local function bottom_of(l)
		return l - top + 1
	end
	local c = { { s = 10, e = 40, d = 0 }, { s = 21, e = 30, d = 1 }, { s = 22, e = 29, d = 2 } }
	eq(state.pick(c, top_of, bottom_of, 5), { 10 }, "line 21 at row 1: in view right under slot 0")
	top = 21
	eq(state.pick(c, top_of, bottom_of, 5), { 10, 21, 22 }, "21 went up; 22 is at row 1, under slot 1")
	eq(state.pick(c, top_of, bottom_of, 2), { 10, 21 }, "at most max")
	top = 29 -- line 30 (the end of 21..30 is line 30's previous: 30 - 1 = e) ... e = 30: bottom row 2
	eq(state.pick(c, top_of, bottom_of, 5), { 10, 21 }, "22..29 ended above slot 2: only two")
	top = 30 -- e = 30 at row 0: its bottom is row 1, the slot is 1
	eq(state.pick(c, top_of, bottom_of, 5), { 10 }, "21..30 slid away when its last line reached its slot")
end)

----------------------------------------------------------------------------------------
-- In a window
----------------------------------------------------------------------------------------

local ss = require("sticky_scroll")
ss.setup({})

-- function f<k>() with a 30-line table and a 20-line if inside
local function lua_lines()
	local lines = { "local M = {}", "" }
	for f = 1, 3 do
		lines[#lines + 1] = ("function M.f%d()"):format(f)
		lines[#lines + 1] = "  local t = {"
		for i = 1, 30 do
			lines[#lines + 1] = ("    a%d = %d,"):format(i, i)
		end
		lines[#lines + 1] = "  }"
		lines[#lines + 1] = "  if t then"
		for i = 1, 20 do
			lines[#lines + 1] = ("    print(%d)"):format(i)
		end
		lines[#lines + 1] = "  end"
		lines[#lines + 1] = "end"
		lines[#lines + 1] = ""
	end
	lines[#lines + 1] = "return M"
	return lines
end

local function lua_buf()
	vim.cmd("enew")
	local buf = api.nvim_get_current_buf()
	api.nvim_buf_set_lines(buf, 0, -1, false, lua_lines())
	vim.bo[buf].filetype = "lua"
	vim.treesitter.start(buf, "lua")
	vim.bo[buf].modified = false
	return buf
end

local function shown(win)
	win = win or api.nvim_get_current_win()
	local st = ss._wins[win]
	local out = {}
	for _, f in ipairs(st and st.floats or {}) do
		out[#out + 1] = api.nvim_win_call(f, function()
			return vim.fn.line(".")
		end)
	end
	return out
end

-- the top line at `top` without moving the cursor rule in: the cursor goes along
-- the icons for line 3 (a function) and 36 (an if), as the plugin's own table has them
local FN, KW = "\u{eabe}", "\u{eb62}"
-- a screen row starts with `want`
local function starts(line, want, msg)
	eq(line:sub(1, #want), want, msg)
end
-- an icon in the statuscolumn: on its background (a space each side), then a space
local function badge(icon, grp)
	return "%#StickyScrollIcon" .. (grp or "Other") .. "# " .. icon .. " %* "
end

local function top_at(top)
	vim.wo.scrolloff = 0
	vim.fn.winrestview({ topline = top, lnum = top + 6 })
	ss.request(api.nvim_get_current_win())
end

test("a window: the scopes of the view stick, as one-row floats", function()
	lua_buf()
	local win = api.nvim_get_current_win()
	top_at(40)
	eq(shown(), { 3, 36 }, "function and if around line 40")
	local st = ss._wins[win]
	local cfg = api.nvim_win_get_config(st.floats[1])
	eq(
		{ cfg.relative, cfg.win, cfg.row, cfg.col, cfg.height, cfg.width },
		{ "win", win, 0, 0, 1, api.nvim_win_get_width(win) },
		"first float"
	)
	eq({ cfg.focusable, cfg.zindex }, { false, 9 }, "not focusable, under the scrollbar")
	eq(api.nvim_win_get_config(st.floats[2]).row, 1, "second row")
	eq(api.nvim_win_get_buf(st.floats[1]), api.nvim_get_current_buf(), "the buffer itself")
	eq(vim.wo[st.floats[1]].winhighlight, vim.wo[st.floats[2]].winhighlight, "the last one as the others: no shadow")
	eq(vim.wo[st.floats[1]].number, false, "numbers: the float's column is its 'statuscolumn'")
	eq(vim.wo[st.floats[1]].statuscolumn, badge(FN), "no numbers in the window: the icon")
	eq(vim.wo[st.floats[2]].statuscolumn, badge(KW), "an if: the keyword icon")
	vim.wo[win].number = true
	vim.wo[win].signcolumn = "yes"
	ss.request(win)
	local t = vim.fn.getwininfo(win)[1].textoff
	eq(
		vim.wo[st.floats[1]].statuscolumn,
		"%#StickyScrollLineNumber#" .. string.rep(" ", t - 2) .. "3 " .. badge(FN),
		"the number right-aligned in the window's gutter, then the icon"
	)
	vim.wo[win].number = false
	vim.wo[win].signcolumn = "auto"
	ss.request(win)

	top_at(60)
	eq(shown(), {}, "a function's first line at the top: nothing above it")
	top_at(61)
	eq(shown(), { 60, 61 }, "its line went under the top row")
	top_at(56)
	eq(shown(), { 3 }, "the if ended above slot 1 (its last line before 'end' passed)")
	top_at(58)
	eq(shown(), {}, "the function's last line before 'end' passed slot 0")
end)

test("at most 5 lines and a quarter of the window", function()
	vim.cmd("enew")
	local lines = {}
	for d = 0, 7 do
		lines[#lines + 1] = string.rep("  ", d) .. "do"
	end
	for i = 1, 60 do
		lines[#lines + 1] = string.rep("  ", 8) .. "x" .. i
	end
	for d = 7, 0, -1 do
		lines[#lines + 1] = string.rep("  ", d) .. "end"
	end
	api.nvim_buf_set_lines(0, 0, -1, false, lines)
	local win = api.nvim_get_current_win()
	top_at(30)
	local h = vim.fn.getwininfo(win)[1].height
	eq(#shown(), math.min(5, math.floor(h * 0.25 + 0.5)), "capped (indentation scopes, 8 deep)")
	vim.cmd("split")
	api.nvim_win_set_height(0, 8)
	top_at(30)
	eq(#shown(), 2, "8 rows: a quarter is 2")
	vim.cmd("close")
	vim.cmd("bwipeout!")
end)

test("the cursor never stays under them: k scrolls, a view scroll moves the cursor", function()
	lua_buf()
	local win = api.nvim_get_current_win()
	vim.fn.winrestview({ topline = 40, lnum = 42 })
	ss.request(win)
	eq(#shown(), 2, "two lines")
	vim.cmd("normal! k") -- to row 1: under the second
	ss.request(win)
	eq(vim.fn.winline() - 1 >= #shown(), true, "cursor below them")
	eq(vim.fn.line("."), 41, "cursor kept its line")
	eq(vim.fn.line("w0") < 40, true, "the view scrolled up")
	-- CTRL-E until the cursor would go under: it moves down instead, the view stays
	local top = vim.fn.line("w0")
	for _ = 1, 6 do
		vim.cmd("normal! \5")
		ss.request(win)
	end
	eq(vim.fn.line("w0"), top + 6, "the view scrolled down")
	eq(vim.fn.winline() - 1 >= #shown(), true, "cursor below them")
	vim.cmd("bwipeout!")
end)

test("zt / z<CR>: the line goes right below the sticky lines, the cursor stays on it", function()
	lua_buf()
	local win = api.nvim_get_current_win()
	vim.fn.winrestview({ topline = 30, lnum = 41 })
	ss.request(win)
	api.nvim_feedkeys("zt", "xt", false) -- typed: vim.on_key sees it
	ss.request(win)
	eq(vim.fn.line("."), 41, "cursor stays")
	eq(vim.fn.winline() - 1, #shown(), "its line right under them")
	eq(#shown() > 0, true, "sticky lines shown")
	-- a scroll by itself still moves the cursor
	for _ = 1, 3 do
		api.nvim_feedkeys("\5", "xt", false)
		ss.request(win)
	end
	eq(vim.fn.winline() - 1 >= #shown(), true, "after CTRL-E the cursor is below them")
	vim.cmd("bwipeout!")
end)

test("folds: a closed fold is one row; scopes inside one are hidden", function()
	lua_buf()
	local win = api.nvim_get_current_win()
	vim.wo[win].foldmethod = "manual"
	vim.cmd("37,56fold") -- the if's body
	vim.fn.winrestview({ topline = 35, lnum = 57 })
	ss.request(win)
	-- rows: 35 '}', 36 'if', fold, 57 'end' ...: the function only
	eq(shown(), { 3 }, "fold as one row")
	vim.cmd("normal! zE")
	vim.cmd("bwipeout!")
end)

test("wrapped lines count their rows", function()
	vim.cmd("enew")
	local lines = { "do" }
	for i = 1, 40 do
		lines[#lines + 1] = "  " .. string.rep("word ", i == 3 and 60 or 2) .. i
	end
	lines[#lines + 1] = "end"
	api.nvim_buf_set_lines(0, 0, -1, false, lines)
	local win = api.nvim_get_current_win()
	vim.wo[win].wrap = true
	top_at(2)
	eq(shown(), { 1 }, "the do block")
	vim.wo[win].wrap = false
	vim.cmd("bwipeout!")
end)

test("which windows: files only; floats, terminals, nofile, excluded ones get none", function()
	lua_buf()
	local win = api.nvim_get_current_win()
	top_at(40)
	eq(#shown(), 2, "a file")
	vim.w[win].sticky_scroll = false
	ss.request(win)
	eq(ss._wins[win], nil, "w:sticky_scroll = false")
	vim.w[win].sticky_scroll = nil
	ss.request(win)
	eq(#shown(), 2, "back")
	vim.bo.buftype = "nofile"
	ss.request(win)
	eq(ss._wins[win], nil, "nofile")
	vim.bo.buftype = ""
	vim.bo.filetype = "dashboard"
	ss.request(win)
	eq(ss._wins[win], nil, "excluded filetype")
	local f = api.nvim_open_win(
		api.nvim_get_current_buf(),
		false,
		{ relative = "editor", row = 1, col = 1, width = 20, height = 5 }
	)
	ss.request(f)
	eq(ss._wins[f], nil, "a float")
	api.nvim_win_close(f, true)
	vim.cmd("bwipeout!")
end)

test("window closed: its sticky lines go with it; :only and :q in a tab", function()
	lua_buf()
	vim.cmd("split")
	local w2 = api.nvim_get_current_win()
	top_at(40)
	assert(#shown(w2) > 0, "shown in the split")
	local fl = vim.deepcopy(ss._wins[w2].floats)
	vim.cmd("close")
	for _, f in ipairs(fl) do
		eq(api.nvim_win_is_valid(f), false, "float closed with its window")
	end
	vim.cmd("split")
	top_at(40)
	vim.cmd("only")
	vim.wait(50)
	ss.request(api.nvim_get_current_win())
	eq(#api.nvim_list_wins() - #shown(), 1, ":only leaves the window and its own sticky lines")
	vim.cmd("tabnew")
	lua_buf()
	top_at(40)
	vim.cmd("q")
	eq(#api.nvim_list_tabpages(), 1, ":q closed the tab")
	vim.cmd("bwipeout!")
end)

test("toggle, info", function()
	lua_buf()
	top_at(40)
	assert(#shown() > 0)
	ss.toggle()
	eq(#shown(), 0, "off")
	eq(ss.is_enabled(), false, "off")
	ss.toggle()
	top_at(40)
	eq(#shown(), 2, "on")
	assert(ss.info():find("scopes from folds"), ss.info())
	vim.cmd("bwipeout!")
end)

test("<leader>gh (focus): none, nothing; one, jumps; several, a picker", function()
	lua_buf()
	local win = api.nvim_get_current_win()
	local real = vim.ui.select
	local asked
	local answer
	vim.ui.select = function(items, opts, cb)
		asked = { items = items, opts = opts }
		cb(answer and items[answer] or nil)
	end
	-- none
	vim.fn.winrestview({ topline = 1, lnum = 5 })
	ss.request(win)
	eq(#shown(), 0, "no sticky lines")
	ss.focus()
	eq({ asked, api.nvim_win_get_cursor(win)[1] }, { nil, 5 }, "nothing asked, cursor stays")
	-- one: straight there
	vim.fn.winrestview({ topline = 35, lnum = 40 }) -- between the table and the if
	ss.request(win)
	eq(shown(), { 3 }, "one sticky line")
	ss.focus()
	eq(asked, nil, "no picker")
	eq(api.nvim_win_get_cursor(win), { 3, 0 }, "jumped to it")
	eq(vim.fn.winline() - 1, #shown(), "right below the sticky lines")
	-- several: the picker, in the header's order
	vim.fn.winrestview({ topline = 40, lnum = 45 })
	ss.request(win)
	eq(shown(), { 3, 36 }, "two")
	answer = 2
	ss.focus()
	eq(asked.opts.prompt, "Sticky header", "prompt")
	eq(
		vim.tbl_map(asked.opts.format_item, asked.items),
		{ " 3  " .. FN .. " function M.f1()", "36    " .. KW .. " if t then" },
		"items: number, depth, icon, text"
	)
	eq(api.nvim_win_get_cursor(win), { 36, 2 }, "picked the second: its first non-blank")
	eq(vim.fn.getjumplist()[1][#vim.fn.getjumplist()[1]].lnum, 45, "where it was is in the jumplist")
	-- cancelled
	vim.fn.winrestview({ topline = 40, lnum = 45 })
	ss.request(win)
	answer = nil
	ss.focus()
	eq(api.nvim_win_get_cursor(win)[1], 45, "cancelled: stays")
	vim.ui.select = real
	vim.cmd("bwipeout!")
end)

test("aerial's symbols: the hook redraws; outline before folds", function()
	local calls = 0
	package.loaded["aerial.config"] = {
		post_add_all_symbols = function(_, items)
			calls = calls + 1
			return items
		end,
	}
	ss.disable()
	ss.enable()
	local cfg = package.loaded["aerial.config"]
	local buf = lua_buf()
	fake_items = { sym(3, 58, { sym(36, 57) }, 3) }
	local out = cfg.post_add_all_symbols(buf, { 1 }, {})
	eq(out, { 1 }, "items passed through")
	eq(calls, 1, "the earlier hook still runs")
	-- aerial.setup() again: its config keys replaced, hooked again on the next window
	local mine = cfg.post_add_all_symbols
	cfg.post_add_all_symbols = function(_, items)
		return items
	end
	vim.api.nvim_exec_autocmds("BufWinEnter", {})
	assert(cfg.post_add_all_symbols ~= mine and cfg.post_add_all_symbols(buf, { 2 }, {})[1] == 2, "re-hooked")
	top_at(40)
	vim.wait(20)
	eq(ss._wins[api.nvim_get_current_win()].model, "outline", "outline first")
	eq(shown(), { 3, 36 }, "from the outline")
	vim.w.sticky_scroll_models = { "folds" }
	top_at(40)
	eq(ss._wins[api.nvim_get_current_win()].model, "folds", "a window's own order")
	vim.w.sticky_scroll_models = nil
	fake_items = nil
	vim.cmd("bwipeout!")
end)

test("screen: text and line numbers as the window shows them, an icon on a background of its own", function()
	local S = dofile(here .. "/lib/screen.lua")
	local s = S.new(60, 20, { "--cmd", "set rtp+=" .. root })
	local ok, err = pcall(function()
		s:lua(
			[[
			vim.o.termguicolors = true
			vim.api.nvim_set_hl(0, "Normal", { fg = "#dddddd", bg = "#202020" })
			vim.api.nvim_set_hl(0, "LineNr", { fg = "#777777" })
			vim.api.nvim_set_hl(0, "NormalFloat", { bg = "#303040" })
			vim.api.nvim_set_hl(0, "Comment", { fg = "#8080ff" })
			vim.api.nvim_set_hl(0, "DiffAdd", { bg = "#003300" })
			vim.api.nvim_set_hl(0, "@keyword.conditional", { fg = "#ff8800" })
			require("sticky_scroll").setup({})
			vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
			-- line 36 as an added line in a diff
			local ns = vim.api.nvim_create_namespace("test_diff")
			vim.api.nvim_buf_set_extmark(0, ns, 35, 0, { line_hl_group = "DiffAdd" })
			vim.bo.filetype = "lua"
			vim.treesitter.start(0, "lua")
			vim.wo.number = true
			vim.fn.winrestview({ topline = 40, lnum = 46 })
		]],
			lua_lines()
		)
		s:lua("require('sticky_scroll').request(vim.api.nvim_get_current_win())")
		starts(s:line(0), "  3  " .. FN .. "  function M.f1(", "first sticky row: number, icon, text")
		starts(s:line(1, true), " 36  " .. KW .. "    if t then", "second")
		-- Normal's background: reported as the default (none) in the window, as itself in a float
		local function bg(row, col)
			return s:cell(row, col, true).bg or 0x202020
		end
		eq(bg(2, 10), 0x202020, "the text below: the editor's background")
		local nr = s:cell(0, 2, true)
		eq({ nr.fg, bg(0, 2) }, { 0x777777, 0x202020 }, "line number: its colour, on the editor's background")
		for col = 4, 6 do
			eq(s:cell(0, col, true).bg, 0x303040, "the icon and a space each side on its background " .. col)
		end
		local icon = s:cell(0, 5, true)
		eq({ icon.text, icon.fg }, { FN, 0x8080ff }, "icon: no aerial colour here, StickyScrollIcon's")
		eq(bg(0, 7), 0x202020, "then a space on the line's background")
		eq(bg(0, 10), 0x202020, "text: the editor's background, as in the window")
		local last = s:cell(1, 30, true)
		eq({ last.bg, last.attrs.underline }, { 0x003300, nil }, "a line's own highlight shows, no shadow")
		eq(s:cell(1, 5, true).bg, 0x303040, "its icon: on the icons' background")
		-- w:sticky_scroll_plain (diff-view's diff colours): those groups drawn plain
		s:lua("vim.w.sticky_scroll_plain = { 'DiffAdd' }")
		s:lua("require('sticky_scroll').request(vim.api.nvim_get_current_win())")
		eq({ bg(1, 30), bg(1, 10) }, { 0x202020, 0x202020 }, "w:sticky_scroll_plain: the editor's background")
		eq({ s:cell(1, 10, true).text, s:cell(1, 10, true).fg }, { "i", 0xff8800 }, "syntax colours kept ('if')")
		eq(s:cell(1, 5, true).bg, 0x303040, "the icon still on its background")
		s:lua("vim.w.sticky_scroll_plain = nil")
		s:lua("vim.wo.relativenumber = true")
		s:lua("require('sticky_scroll').request(vim.api.nvim_get_current_win())")
		starts(s:line(0), " 43  " .. FN .. "  function M.f1(", "relative to the cursor line (46)")
		starts(s:line(1), " 10  " .. KW .. "    if t then", "second")
		s:lua("require('sticky_scroll').setup({ icons = false })")
		s:lua("require('sticky_scroll').request(vim.api.nvim_get_current_win())")
		starts(s:line(0), " 43 function M.f1(", "icons = false: none, the text where the window has it")
		-- StickyScroll { bold = true } (this config): every cell bold, colours as they were
		local kw = s:cell(1, 6, true)
		s:lua("vim.api.nvim_set_hl(0, 'StickyScroll', { bold = true }) vim.cmd('redraw!')")
		local kw_b, plain_b, nr_b = s:cell(1, 6, true), s:cell(0, 13, true), s:cell(0, 2, true)
		eq({ kw_b.text, kw_b.fg, kw_b.attrs.bold }, { "i", kw.fg, true }, "'if': its colour, bold")
		eq({ plain_b.text, plain_b.attrs.bold, bg(0, 13) }, { "M", true, 0x202020 }, "plain text bold, editor's bg")
		eq({ nr_b.fg, nr_b.attrs.bold }, { 0x777777, true }, "line number bold too")
		eq(s:cell(2, 13, true).attrs.bold, nil, "the text below: not bold")
	end)
	s:close()
	assert(ok, err)
end)

test(
	"icons: a fold's node type as a kind; aerial's icon and colour when it is loaded, on the icons' background",
	function()
		local kinds = {}
		for _, t in ipairs({
			"function_declaration",
			"method_definition",
			"class_definition",
			"if_statement",
			"for_in_statement",
			"table_constructor",
			"section",
			"arguments",
		}) do
			kinds[#kinds + 1] = model.kind_of(t) or false
		end
		eq(kinds, { "Function", "Method", "Class", "Keyword", "Keyword", "Object", "Interface", false }, "node types")
		local buf = lua_buf()
		local win = api.nvim_get_current_win()
		local saved = package.loaded["aerial.config"]
		package.loaded["aerial.config"] = {
			icons = {},
			get_icon = function(_, kind)
				return "<" .. kind .. "> "
			end,
		}
		api.nvim_set_hl(0, "AerialFunctionIcon", { fg = "#00ff00" })
		top_at(40)
		local st = ss._wins[win]
		eq(vim.wo[st.floats[1]].statuscolumn, "%#StickyScrollIconFunction# <Function> %* ", "aerial's icon, its group")
		eq(
			vim.wo[st.floats[2]].statuscolumn,
			"%#StickyScrollIconOther# <Keyword>  %* ",
			"no AerialKeywordIcon: StickyScrollIcon's colour; padded to the widest icon, so the texts line up"
		)
		local function hl(name)
			local h = api.nvim_get_hl(0, { name = name })
			return { h.fg, h.bg }
		end
		-- the colour of the kind on StickyScrollIconBackground's background
		api.nvim_set_hl(0, "StickyScrollIcon", { fg = "#8080ff" })
		api.nvim_set_hl(0, "StickyScrollIconBackground", { bg = "#123456" })
		vim.cmd("doautocmd ColorScheme")
		eq({ hl("StickyScrollIconFunction"), hl("StickyScrollIconOther") }, {
			{ 0x00ff00, 0x123456 },
			{ 0x8080ff, 0x123456 },
		}, "made again on ColorScheme")
		-- a ColorScheme handler after the plugin's sets the background: taken once they all ran
		local au = api.nvim_create_autocmd("ColorScheme", {
			callback = function()
				api.nvim_set_hl(0, "StickyScrollIconBackground", { bg = "#654321" })
			end,
		})
		vim.cmd("doautocmd ColorScheme")
		vim.wait(50, function()
			return hl("StickyScrollIconOther")[2] == 0x654321
		end)
		eq(hl("StickyScrollIconOther"), { 0x8080ff, 0x654321 }, "a later handler's background")
		api.nvim_del_autocmd(au)
		api.nvim_set_hl(0, "StickyScrollIconBackground", { link = "NormalFloat" })
		api.nvim_set_hl(0, "StickyScrollIcon", { link = "Comment" })
		vim.cmd("doautocmd ColorScheme")
		package.loaded["aerial.config"] = saved
		api.nvim_set_hl(0, "AerialFunctionIcon", {})
		vim.cmd("bwipeout! " .. buf)
	end
)

test("floats: listed per window, User StickyScrollFloats when they change", function()
	local buf = lua_buf()
	local win = api.nvim_get_current_win()
	local events = {}
	local au = api.nvim_create_autocmd("User", {
		pattern = "StickyScrollFloats",
		callback = function(ev)
			events[#events + 1] = ev.data.win
		end,
	})
	top_at(40)
	eq(#ss.floats(win), 2, "two floats")
	eq(events, { win }, "one event for the window")
	top_at(41)
	eq(#events, 1, "same floats: no event")
	top_at(1)
	eq(ss.floats(win), {}, "none at the top")
	eq(#events, 2, "event when they closed")
	api.nvim_del_autocmd(au)
	vim.cmd("bwipeout! " .. buf)
end)

-- the child's state once its input and scheduled callbacks have run
local function poll(s, code, pred)
	local v
	for _ = 1, 100 do
		v = s:lua(code)
		if pred(v) then
			return v
		end
		vim.wait(20)
	end
	return v
end

test("mouse: click, line number, Shift / Ctrl+click, other buttons, drag, double click, hover", function()
	local S = dofile(here .. "/lib/screen.lua")
	local s = S.new(60, 20, { "--cmd", "set rtp+=" .. root })
	local ok, err = pcall(function()
		s:lua(
			[[
			vim.o.termguicolors = true
			require("sticky_scroll").setup({})
			vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
			vim.bo.filetype = "lua"
			vim.treesitter.start(0, "lua")
			vim.wo.number = true
			_G.at = function(top, cur)
				vim.cmd("stopinsert")
				vim.fn.winrestview({ topline = top, lnum = cur, col = 0, curswant = 0 })
				require("sticky_scroll").request(vim.api.nvim_get_current_win())
				return vim.api.nvim_get_current_win()
			end
			_G.state = function()
				local w = vim.api.nvim_get_current_win()
				return { cur = vim.api.nvim_win_get_cursor(w), top = vim.fn.line("w0"), mode = vim.api.nvim_get_mode().mode,
					row = vim.fn.winline() - 1, n = #require("sticky_scroll").floats(w) }
			end
		]],
			lua_lines()
		)
		local function click(row, col, mods, button)
			s:request("nvim_input_mouse", button or "left", "press", mods or "", 0, row, col)
			s:request("nvim_input_mouse", button or "left", "release", mods or "", 0, row, col)
		end
		local function moved(before)
			return function(v)
				return v.cur[1] ~= before
			end
		end
		s:lua("return at(40, 46)")
		starts(s:line(0), "  3  " .. FN .. "  function M.f1()", "sticky line on row 0")
		-- a click on "M" of line 3: the cursor goes there, out from under the sticky lines
		click(0, 17)
		local st = poll(s, "return state()", moved(46))
		eq(st.cur, { 3, 9 }, "the clicked character")
		eq(st.row, st.n, "right below the sticky lines (VS Code: the least scroll)")
		eq(st.mode, "n", "normal mode")
		eq(
			s:lua("return vim.fn.getjumplist()[1][#vim.fn.getjumplist()[1]].lnum"),
			46,
			"where it was is in the jumplist"
		)
		-- the line number: the line's first non-blank
		s:lua("return at(40, 46)")
		click(1, 1)
		st = poll(s, "return state()", moved(46))
		eq(st.cur, { 36, 2 }, "line 36, first non-blank")
		-- the icon: as the line number
		s:lua("return at(40, 46)")
		click(1, 5)
		st = poll(s, "return state()", moved(46))
		eq(st.cur, { 36, 2 }, "the icon: first non-blank")
		-- Shift+click: the scope's end (VS Code: its last line before the closing one)
		s:lua("return at(40, 46)")
		-- (each step clicks its own column: Neovim counts clicks on one spot within
		-- 'mousetime' as double / triple clicks)
		click(0, 16, "S")
		st = poll(s, "return state()", moved(46))
		eq(st.cur, { 57, 2 }, "function f1's last inner line")
		-- Ctrl+click: the definition of what is clicked (<C-]> through 'tagfunc')
		s:lua([[
			_G.asked = nil
			_G.TF = function(pattern) _G.asked = pattern return {} end
			vim.bo.tagfunc = "v:lua.TF"
			return at(40, 46)
		]])
		click(0, 19, "C")
		st = poll(s, "return state()", moved(46))
		eq(st.cur, { 3, 11 }, "on f1")
		eq(s:lua("return _G.asked"), "f1", "asked for the word clicked")
		-- right button: nothing (it would act on the hidden text)
		s:lua("return at(40, 46)")
		click(0, 20, "", "right")
		vim.wait(100)
		eq(s:lua("return state()").cur, { 46, 0 }, "right click: cursor stays")
		eq(s:lua("return vim.fn.pumvisible()"), 0, "no popup menu")
		-- a drag from a sticky line: the click only, no Visual selection
		s:lua("return at(40, 46)")
		s:request("nvim_input_mouse", "left", "press", "", 0, 0, 21)
		s:request("nvim_input_mouse", "left", "drag", "", 0, 10, 20)
		s:request("nvim_input_mouse", "left", "release", "", 0, 10, 20)
		st = poll(s, "return state()", moved(46))
		eq({ st.cur[1], st.mode }, { 3, "n" }, "jumped, no Visual mode")
		-- a double click: one jump, no word selected
		s:lua("return at(40, 46)")
		click(0, 22)
		click(0, 22)
		vim.wait(100)
		st = poll(s, "return state()", moved(46))
		eq({ st.cur[1], st.mode }, { 3, "n" }, "double click: jumped, normal mode")
		-- insert mode: the cursor goes there, still inserting
		s:lua("at(40, 46) vim.cmd('startinsert')")
		vim.wait(50)
		click(0, 18)
		st = poll(s, "return state()", moved(46))
		eq({ st.cur, st.mode }, { { 3, 10 }, "i" }, "insert mode kept")
		s:lua("vim.cmd('stopinsert')")
		-- off the sticky lines: as usual
		s:lua("return at(40, 46)")
		click(10, 10)
		st = poll(s, "return state()", moved(46))
		eq(st.cur[1], 50, "a click on the text below (row 10)")
		-- hover ('mousemoveevent' on): the line under the mouse is highlighted
		s:lua("vim.o.mousemoveevent = true return at(40, 46)")
		s:request("nvim_input_mouse", "move", "", "", 0, 1, 20)
		local whl = poll(s, "return vim.wo[require('sticky_scroll').floats(0)[2]].winhighlight", function(v)
			return v:find("StickyScrollHover", 1, true) ~= nil
		end)
		assert(whl:find("NormalFloat:StickyScrollHover,", 1, true), whl)
		s:request("nvim_input_mouse", "move", "", "", 0, 10, 20)
		whl = poll(s, "return vim.wo[require('sticky_scroll').floats(0)[2]].winhighlight", function(v)
			return v:find("StickyScrollHover", 1, true) == nil
		end)
		assert(not whl:find("Hover", 1, true), "hover cleared: " .. whl)
		local msgs = s:lua("return vim.fn.execute('messages')")
		assert(msgs:find("\nE426: Tag not found: f1$"), "Ctrl+click's message, short: " .. msgs)
	end)
	s:close()
	assert(ok, err)
end)

test("screen: under a winbar, on the first text rows; a click there hits them", function()
	local S = dofile(here .. "/lib/screen.lua")
	local s = S.new(60, 20, { "--cmd", "set rtp+=" .. root })
	local ok, err = pcall(function()
		s:lua(
			[[
			require("sticky_scroll").setup({})
			vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
			vim.bo.filetype = "lua"
			vim.treesitter.start(0, "lua")
			vim.wo.number = true
			vim.wo.winbar = "BAR"
			vim.fn.winrestview({ topline = 40, lnum = 46 })
			require("sticky_scroll").request(vim.api.nvim_get_current_win())
		]],
			lua_lines()
		)
		starts(s:line(0), "BAR", "winbar row")
		starts(s:line(1, true), "  3  " .. FN .. "  function M.f1()", "first sticky line right under it")
		starts(s:line(2, true), " 36  " .. KW .. "    if t then", "second")
		starts(s:line(3, true), " 42 ", "then the text (40, 41 under them)")
		s:request("nvim_input_mouse", "left", "press", "", 0, 2, 13)
		s:request("nvim_input_mouse", "left", "release", "", 0, 2, 13)
		local cur
		for _ = 1, 100 do
			cur = s:lua("return vim.api.nvim_win_get_cursor(0)")
			if cur[1] ~= 46 then
				break
			end
			vim.wait(20)
		end
		eq(cur, { 36, 5 }, "the click on row 2 went to line 36 ('t' of 'if t')")
	end)
	s:close()
	assert(ok, err)
end)

test("a window's own 'statuscolumn': the sticky line shows what it shows for that line", function()
	local S = dofile(here .. "/lib/screen.lua")
	local s = S.new(60, 20, { "--cmd", "set rtp+=" .. root })
	local ok, err = pcall(function()
		s:lua(
			[[
			vim.o.termguicolors = true
			vim.api.nvim_set_hl(0, "Normal", { fg = "#dddddd", bg = "#202020" })
			vim.api.nvim_set_hl(0, "MyNr", { fg = "#ff0000" })
			require("sticky_scroll").setup({})
			vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
			vim.bo.filetype = "lua"
			vim.treesitter.start(0, "lua")
			vim.wo.number = true
			_G.STC = function() return "%#MyNr#" .. (vim.v.lnum * 2) .. "%=:" end
			vim.wo.statuscolumn = "%!v:lua.STC()"
			vim.fn.winrestview({ topline = 40, lnum = 46 })
			require("sticky_scroll").request(vim.api.nvim_get_current_win())
		]],
			lua_lines()
		)
		local textoff = s:lua("return vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].textoff")
		local l0 = s:line(0)
		eq(l0:sub(1, 2), "6 ", "line 3's own column text (3 * 2)")
		eq(l0:sub(textoff, textoff), ":", "right-aligned part at the gutter's end")
		eq(l0:sub(textoff + 1, textoff + #FN + 11), " " .. FN .. "  function", "the icon, then the text")
		eq(s:cell(0, 0, true).fg, 0xff0000, "its highlight")
		starts(s:line(1, true), "72 ", "line 36")
	end)
	s:close()
	assert(ok, err)
end)

print(("sticky-scroll: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end
vim.cmd("qa!")

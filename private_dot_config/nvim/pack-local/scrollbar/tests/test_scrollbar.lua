-- Headless tests: nvim --clean --headless -l pack-local/scrollbar/tests/test_scrollbar.lua
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local root = vim.fn.fnamemodify(here, ":h")
vim.opt.runtimepath:append(vim.fn.fnamemodify(root, ":h") .. "/core")
vim.opt.runtimepath:append(root)
vim.o.termguicolors = true
-- no columns/lines here: headless keeps an 80x24 grid, and redrawing with other
-- sizes crashes Neovim 0.12 (seen with vim.diagnostic's nvim__redraw)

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
--- SB_ONLY=3,7 runs only those tests (by number).
local function test(name, fn)
	test_no = test_no + 1
	if vim.env.SB_ONLY and not vim.tbl_contains(vim.split(vim.env.SB_ONLY, ","), tostring(test_no)) then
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

local geometry = require("scrollbar.geometry")
local cells = require("scrollbar.cells")
local image = require("scrollbar.image")
local marks = require("scrollbar.marks")
local kitty = require("pack_local.kitty")

----------------------------------------------------------------------------------------
-- Units
----------------------------------------------------------------------------------------

test("slider: VS Code's maths (scrollbarState.ts, scrollBeyondLastLine)", function()
	local t, n = geometry.slider(500, 1000, 250, 20)
	eq({ t, n }, { 125, 250 }, "half the content: half the bar, moving half as fast")
	t, n = geometry.slider(100, 100000, 0, 20)
	eq({ t, n }, { 0, 20 }, "never below the minimum")
	t, n = geometry.slider(100, 100000, 99900, 20)
	eq({ t, n }, { 80, 20 }, "at the end: bottom of the bar")
	eq(geometry.slider(500, 500, 0, 20), nil, "nothing to scroll: no slider")
	eq(geometry.scroll_rows(100, 50), 149, "the last line can scroll to the top")
	eq(geometry.scroll_rows(1, 20), 20, "one line: the view")
	t, n = geometry.slider(50, geometry.scroll_rows(30, 50), 0, 1)
	eq({ t, n }, { 0, 31 }, "a short file still scrolls (past its end): a big slider")
end)

local function palette()
	return {
		background = 0x202020,
		base = 0x202020,
		thumb = { 121, 121, 121, 0.4 },
		border = { 127, 127, 127, 0x4d / 255 },
		error = { 255, 0, 0, 1 },
		warn = { 255, 255, 0, 1 },
		add = { 0, 255, 0, 1 },
		search = { 0, 0, 255, 1 },
		cursor = { 255, 255, 255, 1 },
	}
end

test("lanes: VS Code's thirds after the 1-pixel border; paint order", function()
	eq(image.lanes(21), { left = { 1, 7 }, center = { 7, 15 }, right = { 15, 21 }, full = { 1, 21 } }, "21 px")
	eq(image.lanes(14), { left = { 1, 5 }, center = { 5, 10 }, right = { 10, 14 }, full = { 1, 14 } }, "14 px")
	local order = image.order(palette())
	eq(order[1], "add", "git first (z-index 0)")
	eq(order[#order - 1], "warn", "warnings")
	eq(order[#order], "error", "errors last, on top")
end)

test("image raster: background, marks in lanes, minimum height, cursor, border, slider on top", function()
	local w, h = 21, 640 -- 10 rows of 21x64 px
	local rgba = image.raster({
		w = w,
		h = h,
		dpr = 1.5,
		ratio = h / 100, -- a scroll height of 100 rows
		marks = { { 10, 20, "add" }, { 50, 51, "error" }, { 80, 81, "search" } },
		cursor = 30,
		slider = { 400, 460 },
		palette = palette(),
	})
	eq(#rgba, w * h * 4, "size")
	local function px(x, y)
		local i = (y * w + x) * 4
		return { rgba:byte(i + 1, i + 4) }
	end
	local function near(a, b, what)
		assert(math.abs(a - b) <= 1, ("%s: %d vs %d"):format(what, a, b))
	end
	eq(px(10, 300), { 32, 32, 32, 255 }, "the editor's background, opaque")
	-- error: 6.4 px tall, grown to 9 (6 VS Code px), centred: rows 319..326
	eq(px(15, 319), { 255, 0, 0, 255 }, "error in the right lane")
	eq(px(15, 318)[1], 32, "above it")
	eq(px(15, 327)[1], 32, "below it")
	eq(px(14, 323)[1], 32, "not in the centre lane")
	eq(px(1, 100), { 0, 255, 0, 255 }, "git change in the left lane")
	eq(px(7, 100)[2], 32, "only the left lane")
	eq(px(10, 515), { 0, 0, 255, 255 }, "search match in the centre lane")
	eq(px(1, 192), { 255, 255, 255, 255 }, "cursor: 3 px across the lanes")
	eq(px(20, 191)[1], 255, "cursor top row")
	eq(px(5, 190)[1], 32, "above the cursor")
	near(px(0, 300)[1], 0.151 * 127 + 0.849 * 32, "border at half strength")
	near(px(5, 0)[1], 0.151 * 127 + 0.849 * 32, "top border")
	eq(px(5, 1)[1], 32, "under the top border")
	near(px(5, 430)[1], 0.4 * 121 + 0.6 * 32, "slider over the background")
	near(px(0, 430)[1], 0.4 * 121 + 0.6 * (0.151 * 127 + 0.849 * 32), "slider over the border")
	eq(px(5, 460)[1], 32, "slider bottom (exclusive)")
end)

test("cells: border line, slider to half a row, marks by lane, cursor", function()
	local pal = palette()
	local out = cells.layout(4, { 1, 5 }, {}, nil, pal)
	eq(out[1][1], "▄", "slider from the lower half")
	eq(out[2][1], "▏", "full slider row: the border on it")
	eq(out[2][4], "thumb", "slider row")
	eq(out[3][1], "▀", "upper half")
	eq(out[4][1], "▏", "the border line")
	eq(out[4][4], "ruler", "ruler row")
	eq(out[4][3], 0x202020, "on the background")
	out = cells.layout(4, nil, {
		{ 0.1, 0.2, "warn" },
		{ 0.1, 0.2, "error" },
		{ 3, 3.1, "add" },
		{ 2.5, 2.6, "search" },
	}, 1.5, pal)
	eq(out[1][1], "▋", "diagnostics: the right lane (reversed)")
	eq(out[1][4], "error", "painted last wins")
	eq(out[1][3], 0xff0000, "its colour on the right")
	eq(out[4][1], "▍", "git: the left lane")
	eq(out[3][1], "┃", "search: the centre lane")
	eq(out[2][1], "━", "cursor")
end)

----------------------------------------------------------------------------------------
-- Integration
----------------------------------------------------------------------------------------

local sb = require("scrollbar")
local hl = require("scrollbar.highlights")

local function lines(n, fmt)
	local out = {}
	for i = 1, n do
		out[i] = (fmt or "line %d"):format(i)
	end
	return out
end

local function file_buf(n)
	vim.cmd("enew")
	local buf = api.nvim_get_current_buf()
	api.nvim_buf_set_lines(buf, 0, -1, false, lines(n))
	vim.bo[buf].modified = false
	return buf
end

local function bar_of(win)
	sb._flush()
	return sb._bars[win or api.nvim_get_current_win()]
end
local function bar_lines(bar)
	return api.nvim_buf_get_lines(bar.fbuf, 0, -1, false)
end

sb.setup({ renderer = "cells" })

test("a long file gets a bar over its last column, below a winbar", function()
	file_buf(500)
	local win = api.nvim_get_current_win()
	sb.request(win)
	local bar = bar_of(win)
	assert(bar and bar.fwin and api.nvim_win_is_valid(bar.fwin), "bar shown")
	local cfg = api.nvim_win_get_config(bar.fwin)
	eq(cfg.relative, "win", "relative")
	eq(cfg.col, api.nvim_win_get_width(win) - 1, "last column")
	eq(cfg.focusable, false, "not focusable")
	eq(cfg.height, vim.fn.getwininfo(win)[1].height, "height")
	eq(vim.wo[bar.fwin].winblend, 0, "opaque")
	vim.wo[win].winbar = "bar"
	sb.request(win)
	bar_of(win)
	-- relative="win" rows count from below the winbar (the screen check below)
	eq(api.nvim_win_get_config(bar.fwin).row, 0, "first text row, under the winbar")
	eq(api.nvim_win_get_config(bar.fwin).height, vim.fn.getwininfo(win)[1].height, "text rows only")
	vim.wo[win].winbar = ""
	sb.request(win)
	bar_of(win)
	eq(api.nvim_win_get_config(bar.fwin).row, 0, "no winbar")
end)

test("screen: under a winbar the bar starts on the first text row and leaves the status line alone", function()
	local S = dofile(here .. "/lib/screen.lua")
	local s = S.new(30, 10, { "--cmd", "set rtp+=" .. vim.fn.fnamemodify(root, ":h") .. "/core," .. root })
	local ok, err = pcall(function()
		s:lua([[
			vim.o.termguicolors = true
			local lines = {}
			for i = 1, 200 do
				lines[i] = "line " .. i
			end
			vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
			vim.bo.modified = false
			vim.wo.winbar = "BAR"
			require("scrollbar").setup({ renderer = "cells" })
			require("scrollbar").request(vim.api.nvim_get_current_win())
		]])
		eq(s:line(0):sub(-1), " ", "winbar row: no bar")
		eq(s:cell(1, 29).text ~= " ", true, "first text row: the bar")
		eq(s:cell(7, 29, true).text ~= " ", true, "last text row: the bar")
		eq(s:cell(8, 29, true).text, s:lua("return vim.fn.screenstring(9, 30)"), "status line: its own text")
		eq(s:line(8, true):find("▏", 1, true), nil, "no bar cell on the status line")
	end)
	s:close()
	assert(ok, err)
end)

local function slider_rows(bar)
	local out = {}
	for r, l in ipairs(bar_lines(bar)) do
		local ms = api.nvim_buf_get_extmarks(bar.fbuf, -1, { r - 1, 0 }, { r - 1, -1 }, { details = true })
		local g = ms[1] and ms[1][4].hl_group
		local def = g and api.nvim_get_hl(0, { name = g }) or {}
		local hl = require("scrollbar.highlights")
		local sbg = hl.over(hl.palette.thumb, hl.palette.base)
		if def.bg == sbg or ((l == "▀" or l == "▄") and def.fg == sbg) then
			out[#out + 1] = r
		end
	end
	return out
end

test("slider follows the view, reaching the bottom only past the end", function()
	local win = api.nvim_get_current_win()
	vim.cmd("normal! gg")
	sb.request(win)
	local bar = bar_of(win)
	local rows = #bar_lines(bar)
	local s = slider_rows(bar)
	eq(s[1], 1, "at the top")
	vim.cmd("normal! G")
	sb.request(win)
	bar_of(win)
	s = slider_rows(bar)
	assert(s[1] > rows / 2 and s[#s] < rows, "near the bottom, not on it: " .. vim.inspect(s))
	vim.cmd("normal! zt")
	sb.request(win)
	bar_of(win)
	s = slider_rows(bar)
	eq(s[#s], rows, "last line at the top: at the bottom")
end)

test("Neovide: a bar on the screen's right edge moves its slider by whole rows", function()
	file_buf(500)
	local function half_rows(w)
		local n = 0
		for top = 1, 480, 7 do
			api.nvim_win_call(w, function()
				vim.fn.winrestview({ topline = top })
			end)
			sb.request(w)
			for _, l in ipairs(bar_lines(bar_of(w))) do
				if l == "▀" or l == "▄" then
					n = n + 1
				end
			end
		end
		return n
	end
	local win = api.nvim_get_current_win()
	assert(half_rows(win) > 0, "half rows outside Neovide")
	vim.g.neovide = true
	local ok, err = pcall(function()
		eq(half_rows(win), 0, "Neovide, right edge: whole rows")
		vim.cmd("vsplit") -- the new window, current, is on the left
		local left = api.nvim_get_current_win()
		assert(left ~= win and half_rows(left) > 0, "Neovide, inside the screen: half rows")
	end)
	vim.g.neovide = nil
	vim.cmd("only")
	assert(ok, err)
end)

test("a one-line file: the ruler, no slider; a slider once it grows", function()
	local buf = file_buf(1)
	local win = api.nvim_get_current_win()
	sb.request(win)
	local bar = bar_of(win)
	assert(bar and bar.fwin, "the ruler shows")
	eq(#slider_rows(bar), 0, "nothing to scroll: no slider")
	api.nvim_buf_set_lines(buf, -1, -1, false, lines(300))
	api.nvim_exec_autocmds("TextChanged", { buffer = buf }) -- a script has no main loop to fire it
	vim.wait(400, function()
		return #slider_rows(bar) > 0
	end)
	assert(#slider_rows(bar) > 0, "a slider after the file grew")
end)

test("folds count one row: closing a fold grows the thumb", function()
	local buf = file_buf(400)
	local win = api.nvim_get_current_win()
	vim.wo[win].foldmethod = "manual"
	vim.cmd("normal! gg")
	sb.request(win)
	local bar = bar_of(win)
	local total0 = bar.layout.total
	vim.cmd("10,300fold")
	bar.dirty = true
	sb.request(win)
	bar_of(win)
	assert(bar.layout.total < total0, "fold counted as one row: " .. bar.layout.total .. " vs " .. total0)
	vim.cmd("normal! zE")
	_ = buf
end)

test("excluded: floats, terminals, nofile buffers, dashboards; diff-view panes opt in", function()
	local fbuf = api.nvim_create_buf(false, true)
	api.nvim_buf_set_lines(fbuf, 0, -1, false, lines(300))
	local fw = api.nvim_open_win(fbuf, false, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
	sb.request(fw)
	assert(not (bar_of(fw) or {}).fwin, "no bar in a float")
	api.nvim_win_close(fw, true)

	vim.cmd("vsplit")
	local win = api.nvim_get_current_win()
	api.nvim_win_set_buf(win, fbuf)
	sb.request(win)
	assert(not (bar_of(win) or {}).fwin, "no bar for a nofile buffer")
	vim.w[win].scrollbar = true
	sb.request(win)
	assert((bar_of(win) or {}).fwin, "a pane that opts in gets one")
	vim.w[win].scrollbar = nil

	local dash = file_buf(300)
	vim.bo[dash].filetype = "snacks_dashboard"
	sb.request(win)
	assert(not (bar_of(win) or {}).fwin, "no bar on a dashboard")
	vim.cmd("close")
end)

test("window closed: its bar goes with it; :only re-creates the current one", function()
	file_buf(300)
	vim.cmd("vsplit")
	local win = api.nvim_get_current_win()
	sb.request(win)
	local bar = bar_of(win)
	local fwin = bar.fwin
	assert(fwin, "shown")
	vim.cmd("close")
	assert(not api.nvim_win_is_valid(fwin), "float closed with its window")
	eq(sb._bars[win], nil, "bar dropped")
	local cur = api.nvim_get_current_win()
	sb.request(cur)
	bar_of(cur)
	vim.cmd("vsplit")
	vim.cmd("wincmd p")
	vim.cmd("only") -- closes the other window and every float, ours included
	vim.wait(200, function()
		local b = sb._bars[cur]
		return b and b.fwin and api.nvim_win_is_valid(b.fwin)
	end)
	local b = sb._bars[cur]
	assert(b and b.fwin and api.nvim_win_is_valid(b.fwin), "re-created after :only")
end)

test(":q in a tab with bars closes the tab", function()
	vim.cmd("tabnew")
	file_buf(300)
	sb.request(api.nvim_get_current_win())
	bar_of()
	local tabs = #api.nvim_list_tabpages()
	vim.cmd("q")
	eq(#api.nvim_list_tabpages(), tabs - 1, "tab closed")
end)

test("marks: diagnostics, search while highlighted, cursor", function()
	local buf = file_buf(1000)
	local win = api.nvim_get_current_win()
	local dns = api.nvim_create_namespace("sbtest")
	vim.diagnostic.set(dns, buf, {
		{ lnum = 899, col = 0, severity = vim.diagnostic.severity.ERROR, message = "x" },
		{ lnum = 899, col = 1, severity = vim.diagnostic.severity.HINT, message = "y" },
		{ lnum = 899, col = 2, severity = vim.diagnostic.severity.WARN, message = "w" },
		{ lnum = 99, col = 0, severity = vim.diagnostic.severity.WARN, message = "z" },
	})
	vim.cmd("normal! gg")
	sb.request(win)
	local bar = bar_of(win)
	local s = marks.get(buf)
	eq(#s.diag, 3, "one mark per line and severity; no hints")
	local rows = #bar_lines(bar)
	local r900 = math.floor(899 * rows / geometry.scroll_rows(1000, rows))
	eq(bar_lines(bar)[r900 + 1], "▋", "error mark row: the right lane")
	vim.o.hlsearch = true
	vim.fn.setreg("/", "line 5\\d\\d$")
	vim.cmd("let v:hlsearch = 1")
	api.nvim_exec_autocmds("SafeState", {})
	vim.wait(500, function()
		return #marks.get(buf).search > 0
	end)
	eq(#marks.get(buf).search, 100, "search lines 500-599")
	vim.cmd("nohlsearch")
	api.nvim_exec_autocmds("SafeState", {})
	vim.wait(200, function()
		return #marks.get(buf).search == 0
	end)
	eq(#marks.get(buf).search, 0, "cleared by :nohlsearch")
	vim.diagnostic.reset(dns, buf)
end)

test("search: smartcase like a search, capped, sliced", function()
	vim.o.ignorecase, vim.o.smartcase = true, true
	vim.fn.setreg("/", "line")
	vim.cmd("let v:hlsearch = 1")
	vim.o.hlsearch = true
	eq(marks.search_pattern(), "\\cline", "lower case: ignore case")
	vim.fn.setreg("/", "Line")
	eq(marks.search_pattern(), "Line", "upper case: exact")
	vim.o.ignorecase, vim.o.smartcase = false, false
	local buf = file_buf(30000)
	local s = marks.get(buf)
	local done = false
	vim.fn.setreg("/", "line")
	marks.update_search(buf, function()
		done = true
	end)
	assert(not done, "a big buffer is scanned over several turns")
	vim.wait(2000, function()
		return done
	end)
	eq(#s.search, marks.CAP, "capped")
	vim.cmd("nohlsearch")
end)

test("toggle removes every bar and brings them back", function()
	file_buf(300)
	local win = api.nvim_get_current_win()
	sb.request(win)
	assert(bar_of(win).fwin, "shown")
	sb.toggle()
	eq(next(sb._bars), nil, "none left")
	eq(next(sb._floats), nil, "no floats")
	sb.toggle()
	vim.wait(200, function()
		return (sb._bars[win] or {}).fwin ~= nil
	end)
	assert((sb._bars[win] or {}).fwin, "back")
end)

test("image renderer: placeholders on drawn rows only, alternating ids, no resend when unchanged", function()
	local sent = {}
	kitty._set_sink(function(cmds)
		vim.list_extend(sent, cmds)
	end)
	kitty._set_measure(function()
		return { w = 10, h = 20 }
	end)
	kitty._reset("kitty", "direct")
	sb.setup({ renderer = "auto" })
	file_buf(1000)
	local win = api.nvim_get_current_win()
	vim.cmd("normal! gg")
	sb.request(win)
	local bar = bar_of(win)
	eq(bar.mode, "kitty", "image mode")
	local ls = bar_lines(bar)
	for r, l in ipairs(ls) do
		assert(vim.startswith(l, kitty.PLACEHOLDER), "every row shows the image: " .. r)
	end
	local marks_ = api.nvim_buf_get_extmarks(bar.fbuf, -1, 0, -1, { details = true })
	local g = marks_[1][4].hl_group
	local def = api.nvim_get_hl(0, { name = g })
	eq(("#%06x"):format(def.fg), kitty.id_color(bar.img.ids[bar.img.cur]), "fg names the image")
	eq(def.blend, 0, "kept exact under winblend")
	local n = #sent
	sb.request(win, false)
	bar_of(win)
	eq(#sent, n, "unchanged: nothing sent")
	local first = bar.img.cur
	vim.cmd("normal! 500G")
	vim.wait(100)
	sb.request(win)
	bar_of(win)
	assert(#sent > n, "moved: sent")
	assert(bar.img.cur ~= first, "the other id")
	sb.toggle()
	local deleted = false
	for _, c in ipairs(sent) do
		if c:find("a=d", 1, true) then
			deleted = true
		end
	end
	assert(deleted, "images deleted when bars go")
	sb.toggle()
	kitty._reset("unknown")
	sb.setup({ renderer = "cells" })
end)

----------------------------------------------------------------------------------------
-- The screen as a terminal gets it
----------------------------------------------------------------------------------------

test("screen: VS Code's ruler and slider, colours mixed as VS Code paints them", function()
	local S = dofile(here .. "/lib/screen.lua")
	local s = S.new(60, 12)
	local ok, err = pcall(function()
		s:lua(
			[[
			local core, root = ...
			vim.opt.runtimepath:append(core)
			vim.opt.runtimepath:append(root)
			vim.o.termguicolors = true
			vim.o.wrap = false
			local l = {}
			for i = 1, 25 do l[i] = ("%03d "):format(i) .. string.rep("x", 100) end
			vim.api.nvim_buf_set_lines(0, 0, -1, false, l)
			vim.api.nvim_set_hl(0, "Normal", { fg = "#d0d0d0", bg = "#202020" })
			vim.api.nvim_set_hl(0, "ScrollbarThumb", { fg = "#a0a0a0" })
			vim.api.nvim_set_hl(0, "ScrollbarCursor", { fg = "#ffffff" })
			require("scrollbar").setup({ renderer = "cells" })
			require("scrollbar")._flush()
		]],
			vim.fn.fnamemodify(root, ":h") .. "/core",
			root
		)
		s:sync()
		local last = s.cols - 1
		-- 25 lines in 10 rows: a scroll height of 34 rows, a slider of 5 half rows
		local top = s:cell(0, last, true)
		eq(top.text, "━", "cursor line on the first row")
		eq(top.fg, 0xb1b1b1, "cursor (70%) under the slider (40%)")
		eq(top.bg, 0x535353, "the slider (40%) over the background")
		local mid = s:cell(1, last, true)
		eq(mid.text, "▏", "slider row: the border line on it")
		eq(mid.bg, 0x535353, "slider colour")
		local edge = s:cell(2, last, true)
		eq(edge.text, "▀", "slider ends mid-row")
		eq(edge.fg, 0x535353, "slider colour")
		eq(edge.bg, 0x202020, "the background below it")
		local ruler = s:cell(9, last, true)
		eq(ruler.text, "▏", "the border line, down to the last row")
		eq(ruler.bg, 0x202020, "on the editor's background")
	end)
	s:close()
	assert(ok, err)
end)

print(("scrollbar: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end
vim.cmd("qa!")

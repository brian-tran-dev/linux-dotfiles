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
	if a ~= b then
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

test("thumb: proportional, at least the minimum, none when it all fits", function()
	local t, b = geometry.thumb({ total = 1000, above = 0, height = 50 }, 50, 1)
	eq(t, 0, "top")
	eq(b, 2.5, "bottom")
	t, b = geometry.thumb({ total = 1000, above = 950, height = 50 }, 50, 1)
	eq(b, 50, "at the end")
	t, b = geometry.thumb({ total = 100000, above = 50000, height = 50 }, 50, 1)
	assert(b - t >= 1 - 1e-9, "min one row")
	eq(geometry.thumb({ total = 30, above = 0, height = 50 }, 50, 1), nil, "fits")
	t = geometry.thumb({ total = 30, above = 5, height = 50 }, 50, 1)
	assert(t, "scrolled past a short end still shows")
end)

test("cells: track everywhere, thumb to half a row, marks as edge ticks", function()
	local out = cells.layout(4, { 0.5, 2.5 }, {})
	eq(out[1][1], "▄", "lower half")
	eq(out[2][1], "█", "full")
	eq(out[3][1], "▀", "upper half")
	eq(out[4][1], " ", "track")
	eq(out[4][2], "track", "track cell")
	eq(out[2][2], "thumb", "thumb cell")
	out = cells.layout(4, { 0, 1 }, { { 0.2, 0.3, "hint" }, { 0.1, 0.2, "error" }, { 3, 3.1, "add" }, { 0.5, 0.6, "cursor" } })
	eq(out[1][1], "▕", "diagnostic tick on the right edge")
	eq(out[1][2], "error", "most important wins")
	eq(out[1][3], true, "on the thumb")
	eq(out[4][1], "▏", "git tick on the left edge")
	eq(out[4][3], false, "on the track")
	out = cells.layout(4, { 0, 2 }, { { 1.2, 1.3, "cursor" } })
	eq(out[2][1], "━", "cursor: a line across the thumb")
end)

test("image lanes: thumb inside the track, ticks beside it, all inside the cell", function()
	for w = 6, 30 do
		local l = image.lanes(w)
		assert(l.track[1] >= 0 and l.track[2] <= w and l.track[2] > l.track[1], "track inside at " .. w)
		assert(l.thumb[1] >= l.track[1] and l.thumb[2] <= l.track[2], "thumb in the track at " .. w)
		assert(l.thumb[2] - l.thumb[1] >= 2, "thumb at least 2 px at " .. w)
		assert(l.left[1] == l.track[1] and l.right[2] == l.track[2], "ticks on the edges at " .. w)
	end
end)

test("image raster: track top to bottom, thumb on it, ticks on the edges", function()
	local pal = {
		track = { 50, 50, 50, 255 },
		thumb = { 150, 150, 150, 255 },
		error = { 255, 0, 0, 255 },
		add = { 0, 255, 0, 255 },
		cursor = { 255, 255, 255, 255 },
	}
	local w, ch, rows = 21, 64, 10
	local rgba, used = image.raster({
		w = w,
		h = ch * rows,
		ch = ch,
		thumb = { 128, 320 },
		marks = { { 450, 451, "error" }, { 520, 560, "add" } },
		cursor = 200,
		palette = pal,
	})
	eq(#rgba, w * ch * rows * 4, "size")
	local function px(x, y)
		local i = (y * w + x) * 4
		return { rgba:byte(i + 1, i + 4) }
	end
	local l = image.lanes(w)
	local mid = math.floor((l.track[1] + l.track[2]) / 2)
	eq(px(mid, 40)[1], 50, "track above the thumb")
	eq(px(mid, 600)[1], 50, "track below the thumb")
	eq(px(0, 300)[4], 0, "outside the track: transparent")
	eq(px(mid, 250)[1], 150, "thumb")
	eq(px(mid, 200)[1], 255, "cursor line across the thumb")
	eq(px(l.right[1], 450)[1], 255, "error tick on the right edge")
	eq(px(mid, 450)[1], 50, "not across the track")
	eq(px(l.left[1], 540)[2], 255, "add tick on the left edge")
	for r = 0, rows - 1 do
		assert(used[r], "every row drawn: " .. r)
	end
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
	eq(vim.wo[bar.fwin].winblend, 100, "blended float: drawn cells use blend = 0")
	vim.wo[win].winbar = "bar"
	sb.request(win)
	bar_of(win)
	eq(api.nvim_win_get_config(bar.fwin).row, 1, "under the winbar")
	vim.wo[win].winbar = ""
	sb.request(win)
	bar_of(win)
	eq(api.nvim_win_get_config(bar.fwin).row, 0, "no winbar")
end)

test("thumb follows the view", function()
	local win = api.nvim_get_current_win()
	vim.cmd("normal! gg")
	sb.request(win)
	local bar = bar_of(win)
	local top = bar_lines(bar)
	assert(top[1] ~= " ", "thumb at the top: " .. vim.inspect(top))
	vim.cmd("normal! G")
	sb.request(win)
	bar_of(win)
	local bottom = bar_lines(bar)
	assert(bottom[#bottom] ~= " " and bottom[1] == " ", "thumb at the bottom: " .. vim.inspect(bottom))
end)

test("hidden when the file fits; back when it grows", function()
	local buf = file_buf(5)
	local win = api.nvim_get_current_win()
	sb.request(win)
	local bar = bar_of(win)
	assert(not bar or not bar.fwin, "no bar for a short file")
	api.nvim_buf_set_lines(buf, -1, -1, false, lines(300))
	api.nvim_exec_autocmds("TextChanged", { buffer = buf }) -- a script has no main loop to fire it
	vim.wait(400, function()
		local b = sb._bars[win]
		return b and b.fwin ~= nil
	end)
	bar = sb._bars[win]
	assert(bar and bar.fwin, "shown after the file grew")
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
		{ lnum = 99, col = 0, severity = vim.diagnostic.severity.WARN, message = "z" },
	})
	vim.cmd("normal! gg")
	sb.request(win)
	local bar = bar_of(win)
	local s = marks.get(buf)
	eq(#s.diag, 2, "one mark per line")
	eq(s.diag[2][2], "error", "most severe")
	local rows = #bar_lines(bar)
	local r900 = math.floor(899 / 1000 * rows)
	eq(bar_lines(bar)[r900 + 1], "▕", "error mark row")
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
		assert(vim.startswith(l, kitty.PLACEHOLDER), "every row shows the image (track): " .. r)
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

test("screen: track from top to bottom, thumb on it, exact colours", function()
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
			vim.o.list = true
			vim.o.listchars = "tab:  ,precedes:«,extends:»"
			local l = {}
			for i = 1, 25 do l[i] = ("%03d "):format(i) .. string.rep("x", 100) end
			vim.api.nvim_buf_set_lines(0, 0, -1, false, l)
			vim.api.nvim_set_hl(0, "ScrollbarThumb", { fg = "#a0a0a0" })
			vim.api.nvim_set_hl(0, "ScrollbarTrack", { fg = "#303030" })
			vim.api.nvim_set_hl(0, "ScrollbarCursor", { fg = "#ffffff" })
			require("scrollbar").setup({ renderer = "cells" })
			require("scrollbar")._flush()
		]],
			vim.fn.fnamemodify(root, ":h") .. "/core",
			root
		)
		s:sync()
		local last = s.cols - 1
		local top = s:cell(0, last, true)
		eq(top.text, "━", "cursor line on the first row")
		eq(top.fg, 0xffffff, "cursor colour")
		eq(top.bg, 0xa0a0a0, "thumb colour behind it")
		local thumb = s:cell(1, last, true)
		eq(thumb.text, "█", "thumb")
		eq(thumb.fg, 0xa0a0a0, "thumb colour exact")
		local track = s:cell(8, last, true)
		eq(track.text, " ", "track below the thumb")
		eq(track.bg, 0x303030, "track colour exact, down to the last row")
		eq(s:cell(9, last, true).bg, 0x303030, "last row of the window: track")
	end)
	s:close()
	assert(ok, err)
end)

print(("scrollbar: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end
vim.cmd("qa!")

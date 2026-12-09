-- Panel titles: wrapping, the title strip above the main area, winbar fallback:
-- nvim --clean --headless -l pack-local/diff-view/tests/test_header.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
local header = require("diff_view.header")

local function widths_ok(lines, avail)
	for _, l in ipairs(lines) do
		if api.nvim_strwidth(l) > avail then
			return false
		end
	end
	return true
end

H.test("wrap: break points, separators, long pieces", function()
	local w = header.wrap("old · abc1234 · src/very/long/path/name.lua", 20)
	H.check("fits the width", widths_ok(w, 20), w)
	H.check("joined back it is the same text", table.concat(w, " "):gsub("/ ", "/") == "old · abc1234 · src/very/long/path/name.lua", w)
	H.check("breaks after a slash", w[#w]:find("^%S") ~= nil and w[2]:sub(-1) == "/" or w[1]:sub(-1) == "/", w)
	for _, l in ipairs(w) do
		if l:find("[·→]$") then
			H.check("a separator never ends a line", false, w)
		end
	end
	local t = header.wrap("src/file.lua  ·  HEAD → working tree", 16)
	H.check("separator starts the next line", t[2]:find("^·") ~= nil, t)
	local long = header.wrap("abcdefghijklmnopqrstuvwxyz0123456789", 10)
	H.check("one long piece is cut by characters", #long == 4 and widths_ok(long, 10), long)
	H.check("short text: one line", #header.wrap("a/b.lua", 20) == 1)
	H.check("multibyte widths", widths_ok(header.wrap("dossier/文件名称很长很长很长.lua", 12), 12))
end)

H.test("fit: at most N lines, the end kept", function()
	local title = "new · working tree · packages/some-very-long-folder/another-nested/deeper/still/file_name_here.lua"
	local f = header.fit(title, 24, 3)
	H.check("three lines", #f == 3, f)
	H.check("fits", widths_ok(f, 24), f)
	H.check("cut in the middle", table.concat(f):find("…", 1, true) ~= nil, f)
	H.check("keeps the file name", f[3]:find("file_name_here.lua", 1, true) ~= nil, f)
	H.check("keeps the start", f[1]:find("^new · working tree") ~= nil, f)
	local t = header.title_lines(2, "short.lua", 40, 3)
	H.check("fits in one row", #t.lines == 1 and t.prefix == "[2] ")
	t = header.title_lines(3, title, 40, 3)
	H.check("wrapped under the title", #t.lines > 1 and widths_ok(t.lines, 40 - 4), t)
	t = header.title_lines(3, title, 10, 3)
	H.check("too narrow to wrap: one row", #t.lines == 1)
end)

H.test("render: columns, separators, highlights", function()
	local cols = {
		{ offset = 0, width = 20, prefix = "[2] ", lines = { "old · abc", "path.lua" }, current = true },
		{ offset = 21, width = 5 },
		{ offset = 27, width = 20, prefix = "[3] ", lines = { "new · working tree" } },
	}
	local lines, hls = header.render(cols, 47, 2, "│")
	H.check("two rows of the full width", #lines == 2 and api.nvim_strwidth(lines[1]) == 47 and api.nvim_strwidth(lines[2]) == 47, lines)
	H.check("titles at their columns", lines[1]:find("^%[2%] old · abc") ~= nil and vim.fn.strcharpart(lines[1], 27, 4) == "[3] ", lines)
	H.check("continuation indented", vim.fn.strcharpart(lines[2], 0, 12) == "    path.lua", lines)
	H.check("separators between windows", vim.fn.strcharpart(lines[1], 20, 1) == "│" and vim.fn.strcharpart(lines[2], 26, 1) == "│", lines)
	local groups = {}
	for _, h in ipairs(hls) do
		groups[h[4]] = (groups[h[4]] or 0) + 1
	end
	H.check("number, separator and winbar groups", groups.DiffViewPanelNumber == 2 and groups.WinSeparator == 4 and groups.WinBar and groups.WinBarNC, groups)
end)

-- end to end, in this Neovim (WinResized needs the child below)
vim.o.columns, vim.o.lines = 110, 32
vim.o.hidden = true
vim.g.mapleader = " "
require("diff_view").setup({ preview_debounce_ms = 10, refresh_debounce_ms = 20, edit_debounce_ms = 20 })
local session = require("diff_view.session")
local LONG = "packages/some-very-long-folder-name/another-nested-directory/deeper/file_name_here.lua"
local repo = H.new_repo()
H.write(repo, LONG, "a\nb\nc\n")
H.write(repo, "short.txt", "x\n")
H.commit(repo, "init", "Alice", 1700000000)
H.write(repo, LONG, "a\nB\nc\n")
H.write(repo, "short.txt", "y\n")
vim.cmd.cd(repo)

local function rt()
	local _, r = session._state()
	return r
end

local function float_lines()
	local h = rt().layout.header
	return h and h.fbuf and api.nvim_buf_get_lines(h.fbuf, 0, -1, false) or {}
end

-- the entry is set before the view is rebuilt: wait for the titles to name it
local function shows(path)
	return H.wait(3000, function()
		local r = rt()
		local pane = r and r.layout:panes()[1]
		local t = pane and r.layout.titles and r.layout.titles[pane]
		return r ~= nil and r.entry ~= nil and r.entry.path == path and t ~= nil and t.title:find(path, 1, true) ~= nil
	end)
end

local function select(path)
	local r = rt()
	local idx = r.tree:find(path, "file")
	r.tv:goto_node(idx)
	r.tv.on_preview(idx)
end

H.test("long title: strip above the main area, side menu untouched", function()
	vim.cmd("DiffCommit")
	H.check("session", H.wait(3000, function()
		return rt() and rt().view ~= nil
	end))
	select(LONG)
	H.check("long file shown", shows(LONG))
	local L = rt().layout
	H.check("strip open", L:header_open())
	local pane = L:panes()[1]
	H.check("pane winbar cleared", vim.wo[pane].winbar == "", vim.wo[pane].winbar)
	H.check("side keeps its winbar", vim.wo[L.side_win].winbar:find("[1]", 1, true) ~= nil)
	local fl = float_lines()
	H.check("title wrapped over several rows", #fl >= 2 and fl[1]:find("[2]", 1, true) == 1, fl)
	H.check("file name visible", table.concat(fl, "\n"):find("file_name_here.lua", 1, true) ~= nil, fl)
	local hinfo = vim.fn.getwininfo(L.header.win)[1]
	local pinfo = vim.fn.getwininfo(pane)[1]
	H.check("strip rows = title rows (its status line is the last)", hinfo.height + 1 == #fl, { hinfo.height, #fl })
	H.check("pane starts right below", pinfo.winrow == hinfo.winrow + hinfo.height + 1, { pinfo.winrow, hinfo.winrow })
	local sinfo = vim.fn.getwininfo(L.side_win)[1]
	H.check("side menu full height on the left", sinfo.winrow == hinfo.winrow and sinfo.wincol < hinfo.wincol, { sinfo, hinfo })
	local fcfg = api.nvim_win_get_config(L.header.float)
	H.check("float over the strip, not focusable", fcfg.relative == "win" and fcfg.focusable == false and fcfg.height == #fl)
end)

H.test("multiple view: each title over its own panel", function()
	session.set_view("multiple")
	H.check("multi view", H.wait(3000, function()
		return #rt().layout:panes() == 2 and rt().view ~= nil
	end))
	local L = rt().layout
	H.check("strip open", L:header_open())
	local fl = float_lines()
	local hinfo = vim.fn.getwininfo(L.header.win)[1]
	local right = vim.fn.getwininfo(L:panes()[2])[1]
	H.check("[3] at the right panel's column", vim.fn.strcharpart(fl[1], right.wincol - hinfo.wincol, 3) == "[3]", fl)
	local gutter = L:main_windows()[2]
	H.check("gutter winbar cleared too", vim.wo[gutter].winbar == "")
	local sep = vim.fn.getwininfo(gutter)[1].wincol - hinfo.wincol - 1
	H.check("separator drawn at the window border", vim.fn.strcharpart(fl[1], sep, 1) == "│", { fl[1], sep })
end)

H.test("short title: back to winbars", function()
	select("short.txt")
	H.check("short file shown", shows("short.txt"))
	local L = rt().layout
	H.check("strip closed", not L:header_open())
	local panes = L:panes()
	H.check("winbars back", vim.wo[panes[1]].winbar:find("[2]", 1, true) ~= nil and vim.wo[panes[2]].winbar:find("[3]", 1, true) ~= nil)
	H.check("number never cut off", vim.wo[panes[1]].winbar:find("%<", 1, true) ~= nil)
	H.check("gutter row level with the panes", vim.wo[L:main_windows()[2]].winbar == " ")
	H.check("flat layout again", vim.deep_equal(vim.fn.winlayout()[1], "row") and #vim.fn.winlayout()[2] == 4, vim.fn.winlayout())
end)

H.test("strip: side menu toggles, focus bounces off", function()
	select(LONG)
	H.check("long again", shows(LONG))
	local L = rt().layout
	H.check("strip open", L:header_open())
	session.toggle_side()
	H.check("side closed", not L:side_open() and L:header_open())
	session.toggle_side()
	local hinfo = vim.fn.getwininfo(L.header.win)[1]
	local sinfo = vim.fn.getwininfo(L.side_win)[1]
	H.check("side reopens full height on the left", sinfo.winrow == hinfo.winrow and sinfo.wincol < hinfo.wincol)
	local pane = L:panes()[2]
	api.nvim_set_current_win(pane)
	api.nvim_set_current_win(L.header.win)
	H.wait(200, function()
		return api.nvim_get_current_win() ~= L.header.win
	end)
	H.check("entering the strip goes back", api.nvim_get_current_win() == pane)
	vim.cmd("DEnd")
	H.check("strip buffers gone", #vim.tbl_filter(function(b)
		return api.nvim_buf_get_name(b):find("diffview://%d+/titles") ~= nil
	end, api.nvim_list_bufs()) == 0)
end)

H.test("re-flows when the editor gets narrower (child Neovim)", function()
	local c = H.child()
	c.lua(
		[[
		vim.o.columns, vim.o.lines = 160, 32
		vim.o.hidden = true
		require("diff_view").setup({ preview_debounce_ms = 10, refresh_debounce_ms = 20 })
		vim.cmd.cd(...)
		vim.cmd("DiffCommit")
	]],
		repo
	)
	local function q(code)
		return c.lua(code)
	end
	-- poll with pauses (no RPC from inside vim.wait's condition)
	local function until_true(code)
		for _ = 1, 60 do
			if q(code) then
				return true
			end
			vim.wait(50)
		end
		return false
	end
	H.check("child session", until_true([[local _, rt = require("diff_view.session")._state(); return rt ~= nil and rt.view ~= nil]]))
	q([[
		local _, rt = require("diff_view.session")._state()
		local idx = rt.tree:find("]] .. LONG .. [[", "file")
		rt.tv:goto_node(idx); rt.tv.on_preview(idx)
	]])
	c.input("")
	H.check("long file shown", until_true([[local _, rt = require("diff_view.session")._state(); return rt.entry ~= nil and rt.entry.path == "]] .. LONG .. [[" and rt.view ~= nil]]))
	local wide = q([[local _, rt = require("diff_view.session")._state(); return rt.layout:header_open()]])
	H.check("wide editor: one row is enough", wide == false)
	q([[vim.o.columns = 100]])
	c.input("")
	local narrow = q([[local _, rt = require("diff_view.session")._state(); return rt.layout:header_open()]])
	H.check("narrower: the title wraps", narrow == true)
	q([[vim.o.columns = 160]])
	c.input("")
	local back = q([[local _, rt = require("diff_view.session")._state(); return rt.layout:header_open()]])
	H.check("wide again: back to one row", back == false)
	c.stop()
end)

H.test("j / k through the tree: no jumps, k scrolls at the header (title strip, wrapped sticky path; child Neovim)", function()
	-- folders whose sticky path wraps onto two or three rows in the side menu, and files
	-- with titles long enough to open the title strip, which used to re-split the side
	-- menu and scroll it (and the sticky header then moved the cursor)
	local r2 = H.new_repo()
	local deep = "lib/very_long_folder_name/another_long_folder_name/third"
	local dirs = { "src/page/app/customer/pay", "src/page/app/customer/refund", "src/page/app/admin", deep }
	for _, d in ipairs(dirs) do
		for i = 1, d == deep and 30 or 12 do
			H.write(r2, ("%s/file%02d.lua"):format(d, i), "a\n")
		end
	end
	local long = deep .. "/yet_another_quite_long_folder_name_here/and_more_folders_to_go_for_a_long_title/x"
	for i = 1, 6 do
		H.write(r2, ("%s/f%d.lua"):format(long, i), "a\n")
	end
	H.commit(r2, "init", "Alice", 1700000000)
	for _, rel in ipairs(vim.split(vim.trim(H.git(r2, { "ls-files" })), "\n")) do
		H.write(r2, rel, "a\nb\n")
	end
	local c = H.child()
	c.lua(
		[[
		vim.o.columns, vim.o.lines = 200, 26
		vim.o.hidden = true
		vim.o.scrolloff = 0
		require("diff_view").setup({ preview_debounce_ms = 10, refresh_debounce_ms = 20 })
		vim.cmd.cd(...)
		vim.cmd("DiffCommit")
	]],
		r2
	)
	local function q(code)
		return c.lua(code)
	end
	local ready = false
	for _ = 1, 60 do
		ready = q([[local _, rt = require("diff_view.session")._state(); return rt ~= nil and rt.view ~= nil and rt.tv ~= nil and #rt.tv.rows > 50]])
		if ready then
			break
		end
		vim.wait(50)
	end
	H.check("child session", ready)
	q([[local _, rt = require("diff_view.session")._state(); vim.api.nvim_set_current_win(rt.layout.side_win); vim.api.nvim_win_set_cursor(rt.layout.side_win, { 1, 0 })]])
	c.input("")
	local function snap()
		vim.wait(40)
		return q([[
			local _, rt = require("diff_view.session")._state()
			local w, tv = rt.layout.side_win, rt.tv
			local sticky = tv.sticky_win and vim.api.nvim_win_is_valid(tv.sticky_win) and vim.api.nvim_win_get_height(tv.sticky_win) or 0
			-- the first row shown, counting the blank rows above row 1 as 0, -1, …
			local v = vim.api.nvim_win_call(w, vim.fn.winsaveview)
			return { top = v.topline - v.topfill, cur = vim.api.nvim_win_get_cursor(w)[1], sticky = sticky, strip = rt.layout:header_open(), count = #tv.rows }
		]])
	end
	local prev = snap()
	local bad, strip_scrolled, max_sticky, grew_out = {}, false, 0, false
	local function press(key)
		c.input(key)
		local s = snap()
		local d = s.top - prev.top
		local want = key == "j" and math.min(prev.cur + 1, s.count) or math.max(prev.cur - 1, 1)
		local ok_scroll
		if key == "j" then
			ok_scroll = d >= 0 and d <= 1
		else
			-- k scrolls only when the cursor was at the header's border (or the window's
			-- top) or the header grew: one row, plus the rows it grew by on that press
			local grew = math.max(0, s.sticky - prev.sticky)
			local at_border = prev.cur == prev.top + prev.sticky
			ok_scroll = d <= 0 and d >= -(1 + grew) and (d == 0 or at_border or grew > 0)
		end
		if s.cur ~= want or not ok_scroll or s.cur < s.top + s.sticky then
			bad[#bad + 1] = { key = key, before = prev, after = s }
		end
		if key == "k" and s.sticky > prev.sticky and d < -1 then
			grew_out = true -- the header grew over the cursor: scrolled out by more than one row
		end
		if s.strip ~= prev.strip and s.top > 1 then
			strip_scrolled = true
		end
		max_sticky = math.max(max_sticky, s.sticky)
		prev = s
	end
	for _ = 1, prev.count + 2 do
		press("j")
	end
	for _ = 1, prev.count + 2 do
		press("k")
	end
	H.check("every j / k: the cursor moves one row, j scrolls at most one row, k only at the header's border, the header never over the cursor", #bad == 0, bad[1])
	H.check("the title strip opened or closed with the tree scrolled", strip_scrolled)
	H.check("a wrapped sticky path was shown", max_sticky >= 2, max_sticky)
	H.check("a k press brought the cursor out from under a header that grew", grew_out)
	c.stop()
end)

H.finish("header")

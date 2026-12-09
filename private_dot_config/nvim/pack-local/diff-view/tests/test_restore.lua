-- :diffToggle hide / restore puts the diff back where it was: the same file, the same
-- line followed through changes made while hidden, the same screen row and focus.
-- Hiding from inside the session lands on the diff's file and line in your tab.
-- nvim --clean --headless -l pack-local/diff-view/tests/test_restore.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
vim.g.mapleader = " "
vim.o.hidden = true
require("diff_view").setup({ preview_debounce_ms = 10, refresh_debounce_ms = 20, edit_debounce_ms = 20 })
local session = require("diff_view.session")

local function numbered(n, fmt)
	local t = {}
	for i = 1, n do
		t[i] = (fmt or "line %d"):format(i)
	end
	return t
end
local function text(t)
	return table.concat(t, "\n") .. "\n"
end

local repo = H.new_repo()
local A = numbered(120)
local B = numbered(80, "b line %d")
H.write(repo, "a.lua", text(A))
H.write(repo, "b.lua", text(B))
H.commit(repo, "init", "Alice", 1700000000)
A[10] = "line 10 changed"
table.insert(A, 50, "added at 50")
A[100] = "line 100 changed"
B[30] = "b line 30 changed"
H.write(repo, "a.lua", text(A))
H.write(repo, "b.lua", text(B))
vim.cmd.cd(repo)
local abuf

local function st()
	return session._state()
end

local function shown()
	return H.wait(4000, function()
		local _, rt = st()
		return rt and rt.view ~= nil and rt.entry ~= nil
	end)
end

local function where()
	local _, rt = st()
	local cur = api.nvim_get_current_win()
	local pane
	for i, w in ipairs(rt.layout:panes()) do
		if w == cur then
			pane = i
		end
	end
	return {
		path = rt.entry and rt.entry.path,
		line = rt.view and rt.view:cursor_line(),
		pane = pane,
		side = cur == rt.layout.side_win,
		winline = pane and vim.fn.winline() or nil,
	}
end

-- cursor on line `lnum`, focus on pane `pane` (last pane by default), at screen row 3
local function put(lnum, pane)
	local _, rt = st()
	rt.view:set_cursor_line(lnum)
	local panes = rt.layout:panes()
	local w = panes[pane or #panes]
	api.nvim_set_current_win(w)
	vim.cmd("normal! zt")
	vim.cmd("normal! 2\25")
	return where()
end

-- hide, run `while_hidden`, restore, wait for the diff
local function round(while_hidden)
	vim.cmd("DiffToggle")
	local _, rt = st()
	H.check("hidden", rt == nil)
	if while_hidden then
		while_hidden()
	end
	vim.cmd("DiffToggle")
	H.check("restored", shown())
	return where()
end

-- edit the real buffer of a.lua and write it (as you would in your own tab)
local function edit_a(fn)
	return function()
		abuf = vim.fn.bufnr(repo .. "/a.lua")
		local lines = api.nvim_buf_get_lines(abuf, 0, -1, false)
		fn(lines)
		api.nvim_buf_set_lines(abuf, 0, -1, false, lines)
		api.nvim_buf_call(abuf, function()
			vim.cmd("silent write")
		end)
	end
end

-- hide from inside the session; where you land in your tab
local function hide_here()
	vim.cmd("DiffToggle")
	local _, rt = st()
	local c = api.nvim_win_get_cursor(0)
	return {
		hidden = rt == nil,
		file = api.nvim_buf_get_name(0),
		line = c[1],
		col = c[2],
		text = api.nvim_get_current_line(),
		win = api.nvim_get_current_win(),
		tab = api.nvim_get_current_tabpage(),
	}
end

local function a_line(n)
	return api.nvim_buf_get_lines(vim.fn.bufnr(repo .. "/a.lua"), n - 1, n, false)[1]
end

H.test("single view: same file, line, screen row and focus", function()
	vim.cmd("DiffCommit")
	H.check("session shown", shown())
	local before = put(70)
	H.check("set up on a.lua line 70 in the diff pane", before.path == "a.lua" and before.line == 70 and before.pane == 1, before)
	local after = round()
	H.check("same file and line", after.path == "a.lua" and after.line == 70, after)
	H.check("focus back in the diff pane", after.pane == 1, after)
	H.check("same screen row (not centred)", after.winline == before.winline, { before, after })
end)

H.test("hiding from inside: your tab shows the diff's file at the diff's line", function()
	local origin = api.nvim_list_tabpages()[1]
	local _, rt = st()
	put(70)
	api.nvim_win_set_cursor(0, { api.nvim_win_get_cursor(0)[1], 3 })
	local out = hide_here()
	H.check("hidden, back in your tab", out.hidden and out.tab == origin, out)
	H.check("on a.lua line 70, same column", out.file == repo .. "/a.lua" and out.line == 70 and out.col == 3 and out.text == a_line(70), out)
	H.check("one jump back (CTRL-O) to where you were", #vim.fn.getjumplist()[1] >= 1)
	-- a window of your tab already shows the file: that one is used, the others stay
	vim.cmd("vsplit")
	vim.cmd.edit(repo .. "/b.lua")
	local bwin = api.nvim_get_current_win()
	local awin = vim.fn.win_getid(vim.fn.bufwinnr(repo .. "/a.lua"))
	vim.cmd("DiffToggle")
	H.check("restored", shown())
	put(40)
	out = hide_here()
	H.check("landed in the window showing a.lua", out.win == awin and out.line == 40, { out, awin })
	H.check("the other window still shows b.lua", api.nvim_buf_get_name(api.nvim_win_get_buf(bwin)) == repo .. "/b.lua")
	-- hiding from another tab (not inside the session): nothing is opened or moved
	vim.cmd("DiffToggle")
	H.check("restored", shown())
	put(90)
	vim.cmd("tabnew")
	local newtab = api.nvim_get_current_tabpage()
	vim.cmd("DiffToggle")
	H.check("from another tab: a.lua's window not moved to the diff's line", api.nvim_win_get_cursor(awin)[1] == 40, api.nvim_win_get_cursor(awin))
	H.check("from another tab: b.lua's window untouched", api.nvim_buf_get_name(api.nvim_win_get_buf(bwin)) == repo .. "/b.lua")
	vim.cmd(api.nvim_tabpage_get_number(newtab) .. "tabclose")
	api.nvim_set_current_win(awin)
	vim.cmd("only")
	vim.cmd("DiffToggle")
	H.check("restored", shown())
end)

H.test("single view: the line followed through edits made while hidden", function()
	local before = put(70)
	local want = a_line(70)
	local after = round(edit_a(function(l)
		for k = 1, 5 do
			table.insert(l, 1, "top " .. k)
		end
	end))
	H.check("5 lines added above: the same line, now 75", after.line == 75 and a_line(75) == want, after)
	H.check("still at the same screen row", after.winline == before.winline, { before, after })
	-- the cursor's line edited, with a new line put before it: its edited version
	put(75)
	after = round(edit_a(function(l)
		l[75] = want .. " edited"
		table.insert(l, 75, "qqq zzz unrelated new text")
	end))
	H.check("edited line: on its new version", after.line == 76 and a_line(76) == want .. " edited", { after, a_line(after.line) })
	-- the cursor's line deleted (and the one after): the line that followed them
	put(76)
	local next_line = a_line(78)
	after = round(edit_a(function(l)
		table.remove(l, 76)
		table.remove(l, 76)
	end))
	H.check("deleted line: the line after the deletion", a_line(after.line) == next_line, { after, a_line(after.line) })
end)

H.test("focus kept in the side menu", function()
	put(40)
	local _, rt = st()
	api.nvim_set_current_win(rt.layout.side_win)
	local after = round()
	H.check("side menu focused, diff line kept", after.side and after.line == 40, after)
end)

H.test("multiple view: the focused pane comes back", function()
	session.set_view("multiple")
	H.check("multiple view", shown())
	local before = put(60, 1)
	H.check("left pane focused", before.pane == 1, before)
	local after = round()
	H.check("left pane focused again, same line", after.pane == 1 and after.line == before.line, { before, after })
	local right = put(30, 2)
	after = round()
	H.check("right pane, same line and row", after.pane == 2 and after.line == 30 and after.winline == right.winline, { right, after })
	session.set_view("single")
	shown()
end)

H.test("closing the session tab keeps the position", function()
	put(44)
	vim.cmd("tabclose")
	H.check("hidden by closing the tab", H.wait(2000, function()
		local _, rt = st()
		return rt == nil
	end))
	vim.cmd("DiffToggle")
	H.check("restored", shown())
	local after = where()
	H.check("same line, focus in the diff", after.line == 44 and after.pane == 1, after)
end)

H.test("the file is gone: the next one opens at its first change", function()
	put(70)
	local after = round(function()
		H.git(repo, { "checkout", "-q", "--", "a.lua" })
		api.nvim_buf_call(vim.fn.bufnr(repo .. "/a.lua"), function()
			vim.cmd("silent edit!")
		end)
	end)
	H.check("b.lua at its change, not at line 70", after.path == "b.lua" and after.line == 30, after)
end)

H.test(":dnow: a committed side that changed is followed too", function()
	local C = numbered(120)
	C[60] = "line 60 committed"
	H.write(repo, "a.lua", text(C))
	H.commit(repo, "second", "Bob", 1700001000)
	api.nvim_buf_call(vim.fn.bufnr(repo .. "/a.lua"), function()
		vim.cmd("silent edit!")
	end)
	vim.cmd("DNow")
	H.check(":dnow shown", H.wait(4000, function()
		local _, rt = st()
		return rt and rt.view and rt.entry and rt.entry.path == "a.lua" and not rt.entry.worktree
	end))
	put(80)
	local after = round(function()
		for k = 1, 3 do
			table.insert(C, 1, "head " .. k)
		end
		H.write(repo, "a.lua", text(C))
		H.commit(repo, "third", "Bob", 1700002000)
	end)
	H.check("HEAD's version 3 lines longer above: line 83", after.path == "a.lua" and after.line == 83, after)
	-- hiding from inside while the file has 2 more lines on top (unsaved): the diff's
	-- line (HEAD's version) followed into the file
	local buf = vim.fn.bufnr(repo .. "/a.lua")
	api.nvim_buf_call(buf, function()
		vim.cmd("silent edit!") -- the third commit's text (as on focus with 'autoread')
	end)
	api.nvim_buf_set_lines(buf, 0, 0, false, { "unsaved 1", "unsaved 2" })
	local want = C[83]
	local out = hide_here()
	H.check("landed on HEAD's line 83 in the file: line 85", out.file == repo .. "/a.lua" and out.line == 85 and out.text == want, { out, want })
	api.nvim_buf_call(buf, function()
		vim.cmd("silent edit!")
	end)
	vim.cmd("DiffToggle")
	H.check("restored", shown())
end)

H.test("log session: the same commit and line", function()
	vim.cmd("DEnd")
	vim.cmd.edit(repo .. "/a.lua")
	vim.cmd("DiffLog")
	H.check("history shown", shown())
	local _, rt = st()
	rt.log:next_commit() -- the older commit
	H.check("older commit shown", H.wait(4000, function()
		local _, r = st()
		return r and r.view and r.entry and r.entry.commit and r.entry.commit.hash ~= nil
	end))
	H.wait(200, function()
		return false
	end)
	local s0 = st()
	local hash = s0.log_cursor
	put(66)
	local after = round()
	local s1, rt1 = st()
	H.check("same commit", s1.log_cursor == hash and rt1.entry.commit.hash == hash, { hash, s1.log_cursor })
	H.check("same line and focus", after.line == 66 and after.pane == 1, after)
	-- hiding from inside: the file as it is now, the older commit's line followed in
	local out = hide_here()
	H.check("landed on the file now: 'line 66' at 69", out.file == repo .. "/a.lua" and out.line == 69 and out.text == "line 66", out)
	vim.cmd("DiffToggle")
	H.check("restored", shown())
	vim.cmd("DEnd")
end)

H.test("conflict session: the line followed after resolving above it", function()
	local crepo = H.new_repo()
	local base = numbered(40, "c %d")
	H.write(crepo, "c.txt", text(base))
	H.commit(crepo, "base")
	H.git(crepo, { "checkout", "-q", "-b", "other" })
	base[2] = "theirs"
	H.write(crepo, "c.txt", text(base))
	H.commit(crepo, "theirs")
	H.git(crepo, { "checkout", "-q", "main" })
	base[2] = "ours"
	H.write(crepo, "c.txt", text(base))
	H.commit(crepo, "ours")
	H.real_system({ "git", "-C", crepo, "merge", "other" }, { env = H.author_env() }):wait()
	vim.cmd.cd(crepo)
	vim.cmd("enew")
	vim.cmd("DiffConflict")
	H.check("conflict shown", H.wait(4000, function()
		local _, rt = st()
		return rt and rt.view_kind == "conflict"
	end))
	local buf = vim.fn.bufnr(crepo .. "/c.txt")
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	local target
	for i, l in ipairs(lines) do
		if l == "c 30" then
			target = i
		end
	end
	put(target)
	local after = round(function()
		-- resolve the block (markers and both sides) to one line, as by hand
		local l = api.nvim_buf_get_lines(buf, 0, -1, false)
		local out = {}
		local inside = false
		for _, x in ipairs(l) do
			if x:match("^<<<<<<<") then
				inside = true
				out[#out + 1] = "ours"
			elseif x:match("^>>>>>>>") then
				inside = false
			elseif not inside then
				out[#out + 1] = x
			end
		end
		api.nvim_buf_set_lines(buf, 0, -1, false, out)
	end)
	local now = api.nvim_buf_get_lines(buf, after.line - 1, after.line, false)[1]
	H.check("still on 'c 30' (4 lines up)", now == "c 30" and after.line == target - 4, { target, after, now })
	local out = hide_here()
	H.check("hiding from inside: on c.txt at 'c 30'", out.file == crepo .. "/c.txt" and out.text == "c 30", out)
	vim.cmd("DiffToggle")
	H.check("restored", shown())
	vim.cmd("DEnd")
end)

H.finish("restore")

-- Sessions, commands, keys and abbreviations end to end:
-- nvim --clean --headless -l pack-local/diff-view/tests/test_session.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
vim.g.mapleader = " "
vim.o.hidden = true
require("diff_view").setup({ preview_debounce_ms = 10, refresh_debounce_ms = 20, edit_debounce_ms = 20 })
local session = require("diff_view.session")
local keys = require("diff_view.keys")
local marks = require("diff_view.marks")

local function feed(k)
	api.nvim_feedkeys(api.nvim_replace_termcodes(k, true, true, true), "mx", false)
end

local repo = H.new_repo()
H.write(repo, "src/a.lua", "local a = 1\nlocal b = 2\nlocal c = 3\nreturn a\n")
H.write(repo, "src/b.lua", "x\ny\n")
H.write(repo, "README.md", "# hi\n")
H.commit(repo, "init", "Alice", 1700000000)
H.write(repo, "src/a.lua", "local a = 1\nlocal b = 20\nreturn a\n")
H.write(repo, "README.md", "# hi\nmore\n")
H.write(repo, "new.txt", "brand new\n")
vim.cmd.cd(repo)

local function state()
	return session._state()
end

local function rows()
	local _, rt = state()
	return api.nvim_buf_get_lines(rt.tv.buf, 0, -1, false)
end

local function wait_view()
	return H.wait(3000, function()
		local _, rt = state()
		return rt and rt.view ~= nil
	end)
end

H.test("abbreviations expand only as the whole command", function()
	local m = vim.fn.maparg("diffCommit", "c", true, true)
	H.check("diffCommit abbreviation exists", m and m.lhs == "diffCommit")
	-- evaluate the expr callback in a fake cmdline state
	local cb = m.callback
	local orig_type, orig_line = vim.fn.getcmdtype, vim.fn.getcmdline
	vim.fn.getcmdtype = function()
		return ":"
	end
	vim.fn.getcmdline = function()
		return "diffCommit"
	end
	H.check("whole command expands", cb() == "DiffCommit")
	vim.fn.getcmdline = function()
		return "echo diffCommit"
	end
	H.check("inside other text unchanged", cb() == "diffCommit")
	vim.fn.getcmdtype = function()
		return "/"
	end
	vim.fn.getcmdline = function()
		return "diffCommit"
	end
	H.check("search unchanged", cb() == "diffCommit")
	vim.fn.getcmdtype, vim.fn.getcmdline = orig_type, orig_line
	H.check("no local commands outside a session", vim.fn.exists(":DEnd") == 0 and vim.fn.exists(":DNow") == 0)
end)

H.test(":diffToggle with nothing → message", function()
	local msgs = {}
	local orig = vim.notify
	vim.notify = function(m)
		msgs[#msgs + 1] = m
	end
	vim.cmd("DiffToggle")
	vim.notify = orig
	H.check("No diff session", msgs[1] == "No diff session", msgs)
end)

local origin_tab = api.nvim_get_current_tabpage()

H.test("start a commit session", function()
	vim.cmd("DiffCommit")
	H.check("session started", wait_view())
	local st, rt = state()
	H.check("own tab", api.nvim_get_current_tabpage() ~= origin_tab and rt.layout.tab == api.nvim_get_current_tabpage())
	H.check("kind", st.kind == "commit")
	local r = rows()
	local joined = table.concat(r, "\n")
	H.check("tree lists changed files", joined:find("a.lua", 1, true) and joined:find("README.md", 1, true) and joined:find("new.txt", 1, true), r)
	H.check("untracked status", joined:find("?? ", 1, true) ~= nil, r)
	H.check("unchanged file not listed", not joined:find("b.lua", 1, true))
	H.check("local commands exist", vim.fn.exists(":DEnd") == 2 and vim.fn.exists(":DNow") == 2 and vim.fn.exists(":DInfo") == 2)
	H.check("dend abbreviation exists", vim.fn.maparg("dend", "c", true) ~= "")
	H.check("side menu winbar", vim.wo[rt.layout.side_win].winbar:find("[1]", 1, true) ~= nil)
	H.check("main winbar", vim.wo[rt.layout:panes()[1]].winbar:find("[2]", 1, true) ~= nil)
	H.check("<C-s> on side menu", keys.has(rt.tv.buf, "n", "<C-s>"))
	H.check("panel keys on side menu", keys.has(rt.tv.buf, "n", "<leader>2"))
end)

H.test("moving in the tree previews files; folder shows summary", function()
	local _, rt = state()
	local win = rt.layout.side_win
	api.nvim_set_current_win(win)
	-- first row is the src/ folder
	api.nvim_win_set_cursor(win, { 1, 0 })
	api.nvim_exec_autocmds("CursorMoved", { buffer = rt.tv.buf })
	H.wait(1000, function()
		local _, r = state()
		return r.view_kind == "pane"
	end)
	local _, r2 = state()
	H.check("folder summary pane", r2.view_kind == "pane")
	local text = table.concat(api.nvim_buf_get_lines(r2.pane_buf, 0, -1, false), "\n")
	H.check("summary header", text:find("src/", 1, true) and text:find("read", 1, true), text)
	api.nvim_win_set_cursor(win, { 2, 0 })
	api.nvim_exec_autocmds("CursorMoved", { buffer = rt.tv.buf })
	H.wait(2000, function()
		local _, r = state()
		return r.view_kind == "diff" and r.entry and r.entry.path == "src/a.lua"
	end)
	local _, r3 = state()
	H.check("file diff shown", r3.view_kind == "diff" and r3.entry.path == "src/a.lua", r3.entry)
	local bufs = r3.view:buffers()
	H.check("view keys mapped", #bufs > 0 and keys.has(bufs[1], "n", "<leader>j"))
	local real = vim.fn.bufnr(repo .. "/src/a.lua")
	H.check("editable pane uses the real buffer", vim.tbl_contains(bufs, real))
end)

H.test("real buffer keys fall through outside session windows", function()
	local real = vim.fn.bufnr(repo .. "/src/a.lua")
	-- show the same buffer in the origin tab
	api.nvim_set_current_tabpage(origin_tab)
	api.nvim_win_set_buf(0, real)
	local hit = false
	vim.keymap.set("n", "<leader>j", function()
		hit = true
	end)
	feed(" j")
	H.check("user's global mapping runs outside the session", hit)
	vim.keymap.del("n", "<leader>j")
	local _, rt = state()
	api.nvim_set_current_tabpage(rt.layout.tab)
end)

H.test("sticky header closes with the side menu", function()
	local session = require("diff_view.session")
	-- the test tree is too shallow for a real header; open one the way update_sticky does
	local function show_sticky()
		local _, rt = state()
		local buf = api.nvim_create_buf(false, true)
		rt.tv.sticky_win = api.nvim_open_win(buf, false, {
			relative = "win", win = rt.layout.side_win, row = 0, col = 0,
			width = 10, height = 1, focusable = false, style = "minimal",
		})
		return rt.tv.sticky_win
	end
	local sticky = show_sticky()
	H.check("sticky shown", sticky and api.nvim_win_is_valid(sticky))
	session.toggle_side()
	local st, rt = state()
	H.check("<C-s> closed the side menu", not rt.layout:side_open() and st.side_open == false)
	H.check("<C-s> closed the sticky header", not api.nvim_win_is_valid(sticky) and rt.tv.sticky_win == nil)
	session.toggle_side()
	H.check("side menu back", rt.layout:side_open())
	sticky = show_sticky()
	H.check("sticky shown again", sticky and api.nvim_win_is_valid(sticky))
	api.nvim_win_close(rt.layout.side_win, true)
	H.check(":close also closes the sticky header", not api.nvim_win_is_valid(sticky))
	session.toggle_side()
	H.check("side menu reopened", rt.layout:side_open())
	api.nvim_set_current_win(rt.layout.side_win)
	api.nvim_win_set_cursor(rt.layout.side_win, { 2, 0 })
end)

H.test(":diffToggle hides and restores with state and marks", function()
	local _, rt = state()
	marks.mark(repo, { rt.entry })
	vim.cmd("DiffToggle")
	local st, rt2 = state()
	H.check("hidden", rt2 == nil and st ~= nil)
	H.check("back in origin tab", api.nvim_get_current_tabpage() == origin_tab)
	H.check("local commands removed", vim.fn.exists(":DEnd") == 0)
	H.check("dend abbreviation removed", vim.fn.maparg("dend", "c", true) == "")
	H.check("keys removed everywhere", #keys.buffers() == 0)
	local real = vim.fn.bufnr(repo .. "/src/a.lua")
	H.check("real buffer kept loaded", api.nvim_buf_is_loaded(real))
	H.check("remembers cursor file", st.cursor_path == "src/a.lua")
	vim.cmd("DiffToggle")
	H.check("restored", wait_view())
	local _, rt3 = state()
	H.check("same file selected", rt3.entry and rt3.entry.path == "src/a.lua", rt3.entry)
	H.check("marks kept", marks.count() == 1)
end)

H.test(":dnow / :dcmp / :dwork", function()
	H.write(repo, "src/b.lua", "x\ny\nz\n")
	H.commit(repo, "second", "Bob", 1700001000)
	vim.cmd("DNow")
	H.wait(3000, function()
		local _, rt = state()
		local r = rt and rt.files
		return r and #r == 4
	end)
	local _, rt = state()
	H.check(":dnow lists HEAD's files", rt.files and #rt.files == 4, rt.files and #rt.files)
	vim.cmd("DCmp HEAD~1 HEAD")
	H.wait(3000, function()
		local st = state()
		return st.comparison.mode == "cmp" and rt.files and #rt.files == 4
	end)
	local st = state()
	H.check(":dcmp comparison", st.comparison.mode == "cmp" and st.comparison.a == "HEAD~1")
	vim.cmd("DWork")
	H.wait(3000, function()
		local _, r = state()
		local st = state()
		return st.comparison.mode == "working" and r.files and #r.files == 0
	end)
	local _, r2 = state()
	H.check(":dwork back to working changes (all committed)", r2.files and #r2.files == 0, r2.files)
	H.check("No changes pane", r2.view_kind == "pane")
end)

H.test(":dend forgets everything", function()
	vim.cmd("DEnd")
	local st, rt = state()
	H.check("no state", st == nil and rt == nil)
	H.check("marks wiped", marks.count() == 0)
	H.check("no local commands", vim.fn.exists(":DView") == 0)
	H.check("global commands remain", vim.fn.exists(":DiffCommit") == 2)
	H.check("no session keys", #keys.buffers() == 0)
end)

H.test("conflict session", function()
	local crepo = H.new_repo()
	H.write(crepo, "c.txt", "base\nline\n")
	H.commit(crepo, "base")
	H.git(crepo, { "checkout", "-q", "-b", "other" })
	H.write(crepo, "c.txt", "theirs\nline\n")
	H.commit(crepo, "theirs")
	H.git(crepo, { "checkout", "-q", "main" })
	H.write(crepo, "c.txt", "ours\nline\n")
	H.commit(crepo, "ours")
	H.real_system({ "git", "-C", crepo, "merge", "other" }, { env = H.author_env() }):wait()
	vim.cmd.cd(crepo)
	vim.cmd("enew")
	vim.cmd("DiffConflict")
	H.check("conflict view opened", H.wait(3000, function()
		local _, rt = state()
		return rt and rt.view_kind == "conflict"
	end))
	local _, rt = state()
	local buf = vim.fn.bufnr(crepo .. "/c.txt")
	local view_bufs = rt.view:buffers()
	H.check("accept keys mapped", keys.has(view_bufs[1], "n", "<leader>ao"))
	api.nvim_set_current_win(rt.layout:panes()[1])
	api.nvim_win_set_cursor(0, { 2, 0 })
	feed(" ao")
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	H.check("accept ours", vim.deep_equal(lines, { "ours", "line" }), lines)
	vim.cmd("DEnd")
end)

H.test(":diffConflict without conflicts", function()
	vim.cmd.cd(repo)
	local msgs = {}
	local orig = vim.notify
	vim.notify = function(m)
		msgs[#msgs + 1] = m
	end
	vim.cmd("DiffConflict")
	H.wait(2000, function()
		return #msgs > 0
	end)
	vim.notify = orig
	H.check("No conflicts", msgs[1] == "No conflicts", msgs)
	H.check("nothing opened", select(1, state()) == nil)
end)

H.test("log session", function()
	vim.cmd.cd(repo)
	vim.cmd.edit(repo .. "/src/b.lua")
	vim.cmd("DiffLog")
	H.check("history diff opened", H.wait(5000, function()
		local _, rt = state()
		return rt and rt.view ~= nil and rt.entry and rt.entry.commit ~= nil
	end))
	local _, rt = state()
	H.check("newest commit first", rt.entry and rt.entry.commit.subject == "second", rt.entry and rt.entry.commit)
	H.check("log commands: no :DNow", vim.fn.exists(":DNow") == 0 and vim.fn.exists(":DInfo") == 2)
	vim.cmd("DEnd")
end)

H.test("outside a repository", function()
	local tmp = vim.fn.tempname()
	vim.fn.mkdir(tmp, "p")
	vim.cmd.cd(tmp)
	vim.cmd("enew")
	local msgs = {}
	local orig = vim.notify
	vim.notify = function(m)
		msgs[#msgs + 1] = m
	end
	vim.cmd("DiffCommit")
	H.wait(2000, function()
		return #msgs > 0
	end)
	vim.notify = orig
	H.check("Not a git repository", msgs[1] == "Not a git repository", msgs)
end)

H.finish("session")

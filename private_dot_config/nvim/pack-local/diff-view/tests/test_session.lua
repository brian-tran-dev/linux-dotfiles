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

local function side_bar()
	local _, rt = state()
	return vim.wo[rt.layout.side_win].winbar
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
	H.check("side title counts the tree's files", side_bar():find("^%%#DiffViewPanelNumber#%[1%]%%%* %%<Files %(3%)$") ~= nil, side_bar())
	H.check("one count per tree file", #rt.files == #rt.tree:file_nodes(), { #rt.files, #rt.tree:file_nodes() })
	session.toggle_side()
	session.toggle_side()
	H.check("count kept when the side menu reopens", side_bar():find("Files (3)", 1, true) ~= nil, side_bar())
	H.check("main winbar", vim.wo[rt.layout:panes()[1]].winbar:find("[2]", 1, true) ~= nil)
	H.check("sticky scroll lines on panes", vim.w[rt.layout:panes()[1]].sticky_scroll == true)
	H.check("from treesitter folds on every pane", vim.deep_equal(vim.w[rt.layout:panes()[1]].sticky_scroll_models, { "folds", "indent" }))
	local plain = vim.w[rt.layout:panes()[1]].sticky_scroll_plain or {}
	H.check("no diff colours on the sticky lines", vim.tbl_contains(plain, "DiffViewAdd") and vim.tbl_contains(plain, "DiffViewDeleteNr"), plain)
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
	-- the header is always there while the tree has folders
	local function show_sticky()
		local _, rt = state()
		rt.tv:update_sticky()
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

-- <leader>/ help: capture the context it opens with
local help = require("diff_view.help")
local help_ctx
do
	local orig_open = help.open
	help.open = function(ctx)
		help_ctx = ctx
		return orig_open(ctx)
	end
end

--- Keys the help lists that are not mapped where they should be. `where` maps a
--- group id to the buffers its keys must be mapped on.
local function help_unmapped(where)
	local missing = {}
	for _, g in ipairs(help.content(help_ctx).keys) do
		for _, r in ipairs(g.rows) do
			for _, k in ipairs(r.keys or {}) do
				for _, b in ipairs(where[g.id] or {}) do
					if not keys.has(b, "n", k) then
						missing[#missing + 1] = ("%s %s (buf %d)"):format(g.id, k, b)
					end
				end
			end
		end
	end
	return missing
end

local function help_missing_commands()
	local missing = {}
	for _, g in ipairs(help.content(help_ctx).commands) do
		for _, r in ipairs(g.rows) do
			if vim.fn.exists(":" .. r.cmd) ~= 2 then
				missing[#missing + 1] = r.cmd
			end
		end
	end
	return missing
end

local function row_of(name)
	for i, l in ipairs(rows()) do
		if l:find(name, 1, true) then
			return i
		end
	end
end

--- Wait until the main area shows `path` (a working-tree file: its real buffer).
local function wait_entry(path)
	return H.wait(3000, function()
		local _, rt = state()
		local buf = vim.fn.bufnr(repo .. "/" .. path)
		return rt and rt.view and rt.entry and rt.entry.path == path and buf > 0 and vim.tbl_contains(rt.view:buffers(), buf)
	end)
end

H.test("side menu reopens on the shown file", function()
	local _, rt = state()
	local win = rt.layout.side_win
	api.nvim_set_current_win(win)
	local row = row_of("README.md")
	api.nvim_win_set_cursor(win, { row, 0 })
	api.nvim_exec_autocmds("CursorMoved", { buffer = rt.tv.buf })
	H.check("README.md shown", wait_entry("README.md"))
	local main = rt.layout.main[1]
	H.check("markdown: soft wrap in the single view", vim.wo[main].wrap and vim.wo[main].linebreak, { vim.bo[api.nvim_win_get_buf(main)].filetype })
	local view = rt.view
	session.toggle_side()
	-- a refresh or a count update while hidden redraws the tree buffer, which resets
	-- the cursor Neovim would restore to line 1
	rt.tv:render(rt.tv:current())
	session.toggle_side()
	H.check("cursor back on the shown file", api.nvim_win_get_cursor(rt.layout.side_win)[1] == row, api.nvim_win_get_cursor(rt.layout.side_win))
	api.nvim_exec_autocmds("CursorMoved", { buffer = rt.tv.buf })
	vim.wait(60)
	H.check("landing on it does not open it again", rt.view == view)
	-- closed by :close instead of <C-s>
	api.nvim_win_close(rt.layout.side_win, true)
	rt.tv:render(rt.tv:current())
	session.toggle_side()
	H.check("also after :close", api.nvim_win_get_cursor(rt.layout.side_win)[1] == row)
end)

H.test("markdown soft-wraps in the session's panes, both views; other files do not", function()
	local _, rt = state()
	local function show(path)
		api.nvim_set_current_win(rt.layout.side_win)
		api.nvim_win_set_cursor(rt.layout.side_win, { row_of(vim.fs.basename(path)), 0 })
		api.nvim_exec_autocmds("CursorMoved", { buffer = rt.tv.buf })
		return H.wait(3000, function()
			return rt.view ~= nil and rt.entry ~= nil and rt.entry.path == path
		end)
	end
	local function soft(w)
		return vim.wo[w].wrap and vim.wo[w].linebreak and vim.wo[w].breakindent and not vim.wo[w].list
	end
	session.set_view("multiple")
	H.check("README.md shown side by side", show("README.md") and #rt.layout:panes() == 2)
	local ok = true
	for _, w in ipairs(rt.layout:panes()) do
		ok = ok and soft(w)
	end
	H.check("multi view: both panes soft-wrap (pane options keep it)", ok)
	H.check("src/a.lua shown", show("src/a.lua"), { rows = rows(), entry = rt.entry and rt.entry.path })
	ok = true
	for _, w in ipairs(rt.layout:panes()) do
		ok = ok and not vim.wo[w].wrap and not vim.wo[w].linebreak
	end
	H.check("multi view, lua: nowrap", ok)
	session.set_view("single")
	H.check("README.md again", show("README.md"))
	H.check("single view: soft wrap", soft(rt.layout:panes()[1]))
end)

H.test("<leader>ff picks among the tree's files (commit sessions)", function()
	local _, rt = state()
	H.check("mapped on the tree", keys.has(rt.tv.buf, "n", "<leader>ff"))
	H.check("mapped on the diff pane", keys.has(rt.view:buffers()[1], "n", "<leader>ff"))
	-- vim.ui.select when snacks.nvim is not installed
	local orig_select = vim.ui.select
	local listed
	vim.ui.select = function(items, o, cb)
		listed = vim.tbl_map(function(f)
			return o.format_item(f)
		end, items)
		for _, f in ipairs(items) do
			if f.path == "new.txt" then
				return cb(f)
			end
		end
	end
	api.nvim_set_current_win(rt.layout.side_win)
	feed(" ff")
	vim.ui.select = orig_select
	H.check("only the changed files are listed", listed and #listed == 3 and table.concat(listed, "\n"):find("?? new.txt", 1, true) ~= nil, listed)
	H.check("picked file opens", wait_entry("new.txt"))
	H.wait(500, function()
		return api.nvim_get_current_win() == rt.layout:panes()[1]
	end)
	H.check("its pane gets the focus", api.nvim_get_current_win() == rt.layout:panes()[1])
	H.check("tree cursor follows", api.nvim_win_get_cursor(rt.layout.side_win)[1] == row_of("new.txt"))

	-- snacks.nvim picker when installed (stubbed here)
	local captured
	package.loaded.snacks = {
		picker = {
			pick = function(o)
				captured = o
			end,
			format = {
				filename = function(item)
					return { { item.file, "SnacksPickerFile" } }
				end,
			},
		},
	}
	session.toggle_side() -- pick while the side menu is hidden
	session.find_file()
	package.loaded.snacks = nil
	H.check("snacks picker opened", captured ~= nil and #captured.items == 3, captured and #captured.items)
	local item
	for _, it in ipairs(captured.items) do
		if it.dv_path == "README.md" then
			item = it
		end
	end
	H.check("working-tree files preview the file", item and item.preview == "file" and item.cwd == repo, item)
	local fmt = captured.format(item, {})
	H.check("rows show status then name", fmt[1][1] == " " and fmt[2][1] == "M" and fmt[#fmt][1] == "README.md", fmt)
	local closed = false
	captured.confirm({ close = function()
		closed = true
	end }, item)
	H.check("picker closed on confirm", closed)
	H.check("snacks pick opens the file", wait_entry("README.md"))
	session.toggle_side()
	H.check("reopened menu on the picked file", api.nvim_win_get_cursor(rt.layout.side_win)[1] == row_of("README.md"))
	-- back to src/a.lua for the tests below
	api.nvim_set_current_win(rt.layout.side_win)
	api.nvim_win_set_cursor(rt.layout.side_win, { row_of("a.lua"), 0 })
	api.nvim_exec_autocmds("CursorMoved", { buffer = rt.tv.buf })
	H.check("a.lua again", wait_entry("src/a.lua"))
end)

H.test("<leader>/ help in a commit session", function()
	local _, rt = state()
	api.nvim_set_current_win(rt.layout.side_win)
	feed(" /")
	H.check("opens from the tree", help.is_open() and help_ctx.panel == "tree" and help_ctx.kind == "commit", help_ctx)
	H.check("panel names", vim.deep_equal(help_ctx.panels, { "Files", "diff" }), help_ctx.panels)
	H.check("editable single view", help_ctx.editable == true and help_ctx.view == "single")
	local tree, views = { rt.tv.buf }, rt.view:buffers()
	local missing = help_unmapped({ tree = tree, panel = vim.list_extend({ rt.tv.buf }, views), diff = views, deleted = views })
	H.check("every listed key is mapped", #missing == 0, missing)
	H.check("every listed command exists", #help_missing_commands() == 0, help_missing_commands())
	feed(" /")
	H.check("<leader>/ closes it", not help.is_open() and api.nvim_get_current_win() == rt.layout.side_win)
	api.nvim_set_current_win(rt.layout:panes()[1])
	feed(" /")
	H.check("from the diff pane: diff keys first", help.is_open() and help_ctx.panel == "diff" and help.content(help_ctx).keys[1].id == "diff")
	help.close()
end)

H.test(":diffToggle hides and restores with state and marks", function()
	local _, rt = state()
	session.help()
	H.check("help open before hiding", help.is_open())
	marks.mark(repo, { rt.entry })
	vim.cmd("DiffToggle")
	local st, rt2 = state()
	H.check("hidden", rt2 == nil and st ~= nil)
	H.check("hiding closes the help", not help.is_open())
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
	H.check("side menu open again", rt3.layout:side_open())
	H.check("count back in the side title", H.wait(2000, function()
		return side_bar():find("Files (3)", 1, true) ~= nil
	end), side_bar())
	session.toggle_side()
	vim.cmd("DiffToggle")
	vim.cmd("DiffToggle")
	local restored = wait_view()
	local _, rt4 = state()
	H.check("closed side menu stays closed", restored and not rt4.layout:side_open(), { restored, rt4.layout:side_open(), state().side_open })
	H.check("and the shown file is kept, not the tree's first row", rt4.entry and rt4.entry.path == "src/a.lua", rt4.entry)
	session.toggle_side()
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
	H.check(":dnow count in the side title", side_bar():find("Files (4)", 1, true) ~= nil, side_bar())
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
	H.check("no files: (0)", side_bar():find("Files (0)", 1, true) ~= nil, side_bar())
end)

H.test(":dsingle: one commit against its parent, picker, bad revisions", function()
	local hashes = vim.split(vim.trim(H.git(repo, { "log", "--format=%H" })), "\n")
	local newest, first = hashes[1], hashes[#hashes]
	local function wait_single(commit)
		return H.wait(3000, function()
			local st, r = state()
			return st.comparison.mode == "single" and st.comparison.b_rev == commit and r.files ~= nil and r.tree ~= nil and #r.files > 0
		end)
	end
	H.check(":dsingle exists with its abbreviation", vim.fn.exists(":DSingle") == 2 and vim.fn.maparg("dsingle", "c", true) ~= "")
	vim.cmd("DSingle " .. first:sub(1, 9))
	H.check("short hash resolved", wait_single(first))
	local st, rt = state()
	H.check("first commit: against the empty tree", st.comparison.a_rev == "4b825dc642cb6eb9a060e54bf8d69288fbee4904")
	H.check("label is the short hash", st.comparison.label == first:sub(1, 7))
	local paths = vim.tbl_map(function(f)
		return f.path .. ":" .. f.status
	end, rt.files)
	table.sort(paths)
	H.check("the commit's own files", vim.deep_equal(paths, { "README.md:A", "src/a.lua:A", "src/b.lua:A" }), paths)
	H.check("title names the commit", H.wait(2000, function()
		local pane = rt.layout:panes()[1]
		local t = rt.layout.titles and rt.layout.titles[pane]
		return t and t.title:find(first:sub(1, 7) .. "~1 → " .. first:sub(1, 7), 1, true) ~= nil
	end))
	-- :dinfo describes that commit
	session.info()
	local info = require("diff_view.info")
	H.check(":dinfo opens", H.wait(3000, function()
		return info.is_open()
	end))
	local ilines = api.nvim_buf_get_lines(info._state().buf, 0, -1, false)
	H.check(":dinfo heading", ilines[1]:find(first:sub(1, 7) .. " (first commit)", 1, true) ~= nil, ilines[1])
	info.close()

	-- bad revisions: a message, the comparison stays
	local msgs = {}
	local orig_notify = vim.notify
	vim.notify = function(m)
		msgs[#msgs + 1] = m
	end
	vim.cmd("DSingle nope")
	vim.cmd("DSingle --output=/tmp/x")
	vim.cmd("DCmp --output=/tmp/x HEAD")
	H.wait(2000, function()
		return #msgs >= 3
	end)
	vim.notify = orig_notify
	H.check("unknown revision", vim.tbl_contains(msgs, "Not a commit: nope"), msgs)
	H.check("leading dash refused", vim.tbl_contains(msgs, "Not a commit: --output=/tmp/x") and vim.tbl_contains(msgs, "Not a revision: --output=/tmp/x"), msgs)
	H.check("comparison unchanged", state().comparison.b_rev == first)

	-- no argument: vim.ui.select when snacks.nvim is not installed
	local orig_select = vim.ui.select
	local listed
	vim.ui.select = function(items, o, cb)
		listed = vim.tbl_map(o.format_item, items)
		cb(items[1])
	end
	vim.cmd("DSingle")
	H.check("list shown", H.wait(2000, function()
		return listed ~= nil
	end))
	vim.ui.select = orig_select
	H.check("newest first", #listed == #hashes and listed[1]:find(newest:sub(1, 7), 1, true) == 1, listed)
	H.check("subject and author", listed[1]:find("second", 1, true) ~= nil and listed[1]:find("Bob", 1, true) ~= nil, listed[1])
	H.check("the shown commit is marked", listed[#listed]:find("← shown", 1, true) ~= nil and not listed[1]:find("← shown", 1, true), listed)
	H.check("picked commit shown", wait_single(newest))
	vim.cmd("DSingle " .. first)
	H.check("first commit shown again", wait_single(first))

	-- snacks.nvim picker when installed (stubbed here)
	local captured
	package.loaded.snacks = { picker = { pick = function(o)
		captured = o
	end } }
	session.pick_commit()
	H.wait(2000, function()
		return captured ~= nil
	end)
	package.loaded.snacks = nil
	H.check("snacks picker opened", captured ~= nil and #captured.items == #hashes)
	-- reopened: the list starts on the commit shown now (the last row here)
	local viewed, targeted
	local fake = {
		items = function()
			return captured.items
		end,
		list = {
			view = function(_, i)
				viewed = i
			end,
			set_target = function(_, i)
				targeted = i
			end,
		},
	}
	captured.on_show(fake)
	H.check("opens on the shown commit's row", viewed == #hashes, viewed)
	viewed = nil
	fake.items = function()
		return {}
	end
	captured.on_show(fake)
	H.check("rows not matched yet: targeted for the next render", viewed == nil and targeted == #hashes, targeted)
	local item = captured.items[#captured.items]
	local fmt = captured.format(item)
	H.check("row: hash, date, subject, author", fmt[1][1] == first:sub(1, 7) and fmt[1][2] == "DiffViewLogHash" and fmt[#fmt][1]:find("Alice", 1, true) ~= nil, fmt)
	local shown_lines
	local ctx = {
		item = item,
		preview = {
			reset = function() end,
			set_lines = function(_, l)
				shown_lines = l
			end,
			highlight = function() end,
			set_title = function() end,
		},
		picker = { current = function()
			return item
		end },
	}
	captured.preview(ctx)
	H.check("preview: message and changed files", H.wait(3000, function()
		local t = shown_lines and table.concat(shown_lines, "\n") or ""
		return t:find("init", 1, true) ~= nil and t:find("src/a.lua", 1, true) ~= nil
	end), shown_lines)
	H.check("preview header", shown_lines[1] == "commit " .. first and shown_lines[2]:find("Alice", 1, true) ~= nil, shown_lines)
	local closed = false
	captured.confirm({ close = function()
		closed = true
	end }, captured.items[1])
	H.check("confirm closes and shows the commit", closed and wait_single(newest))
	captured = nil
	package.loaded.snacks = { picker = { pick = function(o)
		captured = o
	end } }
	session.pick_commit()
	H.wait(2000, function()
		return captured ~= nil
	end)
	package.loaded.snacks = nil
	viewed = nil
	fake.items = function()
		return captured.items
	end
	captured.on_show(fake)
	H.check("reopened after picking: on that commit (the first row)", viewed == 1, viewed)
	vim.cmd("DWork")
	H.wait(3000, function()
		return state().comparison.mode == "working"
	end)
end)

H.test("right-click in the tree from any panel (child Neovim)", function()
	local crepo = H.new_repo()
	H.write(crepo, "src/one.lua", "1\n")
	H.write(crepo, "src/two.lua", "2\n")
	H.write(crepo, "README.md", "r\n")
	H.commit(crepo, "init", "Alice", 1700000000)
	H.write(crepo, "src/one.lua", "1\nmore\n")
	H.write(crepo, "src/two.lua", "2\nmore\n")
	H.write(crepo, "README.md", "r\nmore\n")
	local c = H.child()
	c.lua(
		[[
		vim.o.columns, vim.o.lines = 120, 30
		vim.o.mouse = "a"
		vim.g.mapleader = " "
		vim.o.hidden = true
		require("diff_view").setup({ preview_debounce_ms = 10, refresh_debounce_ms = 20, icons = false })
		vim.cmd.cd(...)
		vim.cmd("DiffCommit")
		_G.S = require("diff_view.session")
		_G.rt = function() return select(2, _G.S._state()) end
		-- screen position (0-based) of the tree row showing `name`
		_G.pos = function(name)
			local r = _G.rt()
			local info = vim.fn.getwininfo(r.layout.side_win)[1]
			for i, l in ipairs(vim.api.nvim_buf_get_lines(r.tv.buf, 0, -1, false)) do
				if l:find(name, 1, true) then
					-- the blank rows above row 1 (the sticky header sits on them) push it down
					local v = vim.api.nvim_win_call(r.layout.side_win, vim.fn.winsaveview)
					return { info.winrow - 1 + info.winbar + i - v.topline + v.topfill, info.wincol + 1 }
				end
			end
		end
		_G.node = function(path, kind)
			local r = _G.rt()
			return r.tree.nodes[r.tree:find(path, kind)]
		end
	]],
		crepo
	)
	local function until_true(code)
		for _ = 1, 60 do
			if c.lua(code) then
				return true
			end
			vim.wait(50)
		end
		return false
	end
	H.check("child session", until_true([[local r = _G.rt(); return r ~= nil and r.view ~= nil and r.entry ~= nil]]))
	local src = c.lua([[return _G.pos("src")]])
	c.click("right", src[1], src[2])
	H.check("right-click in the tree collapses the folder", c.lua([[return _G.node("src", "dir").expanded]]) == false)
	H.check("the cursor's file was inside: cursor on the folder", c.lua([[local r = _G.rt(); return r.tv:current() == r.tree:find("src", "dir")]]))
	-- from the diff pane: the folder toggles, focus stays in the pane
	c.lua([[vim.api.nvim_set_current_win(_G.rt().layout:panes()[1])]])
	src = c.lua([[return _G.pos("src")]])
	c.click("right", src[1], src[2])
	H.check("from the pane: folder expands (a quick second click: <2-RightMouse>)", c.lua([[return _G.node("src", "dir").expanded]]) == true)
	H.check("focus stays in the pane", c.lua([[return vim.api.nvim_get_current_win() == _G.rt().layout:panes()[1] ]]))
	-- a file opens and gets the focus
	local readme = c.lua([[return _G.pos("README.md")]])
	c.click("right", readme[1], readme[2])
	H.check("file opens", until_true([[local r = _G.rt(); return r.entry.path == "README.md" and r.view ~= nil and vim.tbl_contains(r.view:buffers(), vim.fn.bufnr(vim.fn.getcwd() .. "/README.md"))]]))
	H.check("its pane is focused", until_true([[return vim.api.nvim_get_current_win() == _G.rt().layout:panes()[1] ]]))
	-- anywhere else the right button keeps its normal behaviour; 'mousemodel' extend here
	-- (the popup menu would wait for a choice): the click moves the cursor and selects
	local p = c.lua([[
		vim.o.mousemodel = "extend"
		local w = _G.rt().layout:panes()[1]
		vim.api.nvim_win_set_cursor(w, { 1, 0 })
		local info = vim.fn.getwininfo(w)[1]
		return { info.winrow - 1 + info.winbar + 1, info.wincol + info.textoff + 1 }
	]])
	c.click("right", p[1], p[2])
	local after = c.lua([[return { vim.api.nvim_win_get_cursor(_G.rt().layout:panes()[1])[1], vim.api.nvim_get_mode().mode }]])
	c.input("<Esc>")
	H.check("in a pane: normal right-click", after[1] == 2 and after[2]:lower() == "v", after)
	H.check("tree untouched", c.lua([[return _G.node("src", "dir").expanded]]) == true)
	-- the sticky header (on the blank row above row 1 here): a click on a folder name in
	-- it collapses that folder
	local hdr = c.lua([[
		local r = _G.rt()
		local w = r.layout.side_win
		vim.api.nvim_set_current_win(w)
		vim.api.nvim_win_set_cursor(w, { r.tv.row_of[r.tree:find("src/one.lua", "file")], 0 })
		r.tv:update_sticky()
		local info = vim.fn.getwininfo(w)[1]
		local v = vim.api.nvim_win_call(w, vim.fn.winsaveview)
		return { row = info.winrow - 1 + info.winbar, col = info.wincol - 1, text = vim.api.nvim_buf_get_lines(r.tv.sticky_buf, 0, -1, false), fill = v.topfill }
	]])
	H.check("header over the blank row above row 1", hdr.fill == #hdr.text and hdr.text[1] == " src/", hdr)
	c.click("right", hdr.row, hdr.col + 2)
	H.check("click on a folder name in the header collapses it", c.lua([[return _G.node("src", "dir").expanded]]) == false)
	H.check("the cursor on that folder", c.lua([[local r = _G.rt(); return r.tv:current() == r.tree:find("src", "dir")]]))
	c.stop()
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

H.test(":diffCommit now / work", function()
	local msgs = {}
	local orig = vim.notify
	vim.notify = function(m)
		msgs[#msgs + 1] = m
	end
	vim.cmd("DiffCommit later")
	vim.notify = orig
	H.check("other arguments: usage", msgs[1] == "Usage: :diffCommit [work|now]", msgs)
	H.check("completes work and now", vim.deep_equal(vim.fn.getcompletion("DiffCommit ", "cmdline"), { "work", "now" }), vim.fn.getcompletion("DiffCommit ", "cmdline"))
	vim.cmd("DiffCommit now")
	H.check("session up", wait_view() and H.wait(3000, function()
		local _, r = state()
		return r and r.files ~= nil and #r.files > 0
	end))
	local st, rt = state()
	H.check("comparison: HEAD against its parent", st.kind == "commit" and st.comparison.mode == "now" and st.comparison.b_rev ~= nil)
	local head_files = vim.split(vim.trim(H.git(repo, { "show", "--name-only", "--format=", "HEAD" })), "\n")
	H.check("HEAD's files", #rt.files == #head_files, { #rt.files, head_files })
	H.check("title names it", H.wait(2000, function()
		local t = rt.layout.titles and rt.layout.titles[rt.layout:panes()[1]]
		return t ~= nil and t.title:find("HEAD~1 → HEAD", 1, true) ~= nil
	end))
	H.check(":dwork available", vim.fn.exists(":DWork") == 2)
	vim.cmd("DiffCommit work")
	H.check("work: the working changes", H.wait(3000, function()
		local st2, r2 = state()
		return st2.comparison.mode == "working" and r2 ~= nil and r2 ~= rt and r2.view_kind ~= nil
	end))
	vim.cmd("DEnd")
end)

H.test("a reply for an ended session is ignored by the next one", function()
	local status = require("diff_view.status")
	local orig_working = status.working
	local stale
	status.working = function(_, cb)
		stale = cb -- held back: answered after the session has ended
	end
	vim.cmd("DiffCommit")
	H.wait(3000, function()
		return stale ~= nil
	end)
	status.working = orig_working
	vim.cmd("DEnd")
	vim.cmd("DiffCommit")
	H.check("new session listed", H.wait(3000, function()
		local _, r = state()
		return r ~= nil and r.files ~= nil
	end))
	stale({ { path = "STALE.txt", status = " M", kind = "working", worktree = true } })
	local _, r = state()
	H.check("stale reply not applied", not vim.tbl_contains(vim.tbl_map(function(f)
		return f.path
	end, r.files), "STALE.txt"))
	vim.cmd("DEnd")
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
	H.check("conflict side title counts files", side_bar():find("Conflicts (1)", 1, true) ~= nil, side_bar())
	local buf = vim.fn.bufnr(crepo .. "/c.txt")
	local view_bufs = rt.view:buffers()
	H.check("accept keys mapped", keys.has(view_bufs[1], "n", "<leader>ao"))
	H.check("no <leader>ff in conflict sessions", not keys.has(view_bufs[1], "n", "<leader>ff") and not keys.has(rt.tv.buf, "n", "<leader>ff"))
	api.nvim_set_current_win(rt.layout:panes()[1])
	feed(" /")
	H.check("help from a conflict pane", help.is_open() and help_ctx.panel == "conflict" and help_ctx.kind == "conflict")
	local cmissing = help_unmapped({ conflict = view_bufs, panel = vim.list_extend({ rt.tv.buf }, view_bufs), tree = { rt.tv.buf } })
	H.check("conflict: every listed key is mapped", #cmissing == 0, cmissing)
	H.check("conflict: every listed command exists", #help_missing_commands() == 0, help_missing_commands())
	help.close()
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
	H.check("history title has no file count", side_bar():find("History", 1, true) ~= nil and not side_bar():find("(", 1, true), side_bar())
	H.check("log commands: no :DNow", vim.fn.exists(":DNow") == 0 and vim.fn.exists(":DInfo") == 2)
	H.check("no <leader>ff in history sessions", not keys.has(rt.log_buf, "n", "<leader>ff"))
	api.nvim_set_current_win(rt.layout.side_win)
	feed(" /")
	H.check("help from the history list", help.is_open() and help_ctx.panel == "log" and help_ctx.kind == "log" and help_ctx.editable == false)
	local lviews = rt.view:buffers()
	local lmissing = help_unmapped({ log = { rt.log_buf }, panel = vim.list_extend({ rt.log_buf }, lviews), diff = lviews })
	H.check("history: every listed key is mapped", #lmissing == 0, lmissing)
	H.check("history: every listed command exists", #help_missing_commands() == 0, help_missing_commands())
	help.close()
	-- the cursor wandered to another commit; reopening the menu brings it back to the shown one
	local side = rt.layout.side_win
	api.nvim_win_set_cursor(side, { api.nvim_buf_line_count(rt.log_buf), 0 })
	session.toggle_side()
	session.toggle_side()
	local cur = api.nvim_win_get_cursor(rt.layout.side_win)[1]
	H.check("history menu reopens on the shown commit", rt.log:_index_at(cur) == rt.log.selected, { cur, rt.log.selected })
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

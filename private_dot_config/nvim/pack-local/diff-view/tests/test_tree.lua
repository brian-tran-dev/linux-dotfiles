-- File tree, side-menu keys, sticky header, marks and copy modal:
-- nvim --clean --headless -l pack-local/diff-view/tests/test_tree.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
local tree_mod = require("diff_view.tree")
local tree_view = require("diff_view.tree_view")
local marks = require("diff_view.marks")
local config = require("diff_view.config")
require("diff_view.highlights").setup()
vim.g.mapleader = " "

local function f(path, extra)
	local e = { path = path, status = " M", kind = "working", worktree = false, added = 1, removed = 0, old_sha = "a" .. path, new_sha = "b" .. path }
	for k, v in pairs(extra or {}) do
		e[k] = v
	end
	return e
end

local FILES = {
	f("src/components/ui/Button.tsx"),
	f("src/components/ui/Input.tsx"),
	f("src/app.ts", { added = 5, removed = 2 }),
	f("src/Zeta.ts"),
	f("README.md"),
	f("docs/a.md"),
	f("docs/b.md"),
	f("lib/deep/one/x.lua"),
}

local function names(t)
	local out = {}
	for _, i in ipairs(t:visible()) do
		local n = t.nodes[i]
		out[#out + 1] = string.rep(" ", n.depth) .. n.name
	end
	return out
end

H.test("build: folders first, case-insensitive, flattened chains", function()
	local t = tree_mod.build(FILES, { flatten_dirs = true })
	local got = names(t)
	local want = {
		"docs",
		" a.md",
		" b.md",
		"lib/deep/one",
		" x.lua",
		"src",
		" components/ui",
		"  Button.tsx",
		"  Input.tsx",
		" app.ts",
		" Zeta.ts",
		"README.md",
	}
	H.check("rows", vim.deep_equal(got, want), got)
	local src = t:find("src", "dir")
	H.check("folder totals", t.nodes[src].added == 8 and t.nodes[src].removed == 2, t.nodes[src])
	H.check("folder file count", t.nodes[src].count == 4)
end)

H.test("siblings, parent, collapse others, expand all", function()
	local t = tree_mod.build(FILES, {})
	local docs, lib, src = t:find("docs", "dir"), t:find("lib/deep/one", "dir"), t:find("src", "dir")
	H.check("next sibling skips subtree", t:next_sibling(docs) == lib)
	H.check("prev sibling", t:prev_sibling(src) == lib)
	local readme = t:find("README.md")
	H.check("folder → next row with same parent (a file)", t:next_sibling(src) == readme)
	H.check("end of list", t:next_sibling(readme) == nil)
	local button = t:find("src/components/ui/Button.tsx")
	local ui = t.nodes[button].parent
	H.check("parent of file", t.nodes[ui].path == "src/components/ui")
	t.nodes[ui].expanded = false
	t:collapse_others(ui)
	H.check("ancestor kept open", t.nodes[src].expanded == true)
	H.check("own state kept", t.nodes[ui].expanded == false)
	H.check("others collapsed", t.nodes[docs].expanded == false and t.nodes[lib].expanded == false)
	t:expand_all()
	H.check("expand all", t.nodes[docs].expanded and t.nodes[ui].expanded)
	H.check("files_in folder", #t:files_in(src) == 4)
end)

-- tree view in a real window
local function make_view(files)
	local t = tree_mod.build(files, {})
	local previews, opened = {}, {}
	local tv = tree_view.new({
		root = "/repo",
		tree = t,
		opts = vim.tbl_extend("force", config.options, { preview_debounce_ms = 10, icons = false }),
		on_preview = function(idx)
			previews[#previews + 1] = idx
		end,
		on_open = function(idx)
			opened[#opened + 1] = idx
		end,
	})
	vim.cmd("vsplit")
	local win = api.nvim_get_current_win()
	api.nvim_win_set_width(win, 35)
	tv:set_win(win)
	return tv, previews, opened, win
end

local function feed(keys)
	api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, true, true), "mx", false)
end

H.test("tree view keys", function()
	local tv, previews, opened, win = make_view(FILES)
	local lines = api.nvim_buf_get_lines(tv.buf, 0, -1, false)
	H.check("rendered rows", #lines == 12, lines)
	H.check("status letters and counts", lines[2]:find(" M", 1, true) ~= nil and lines[2]:find("+1", 1, true) ~= nil, lines[2])
	H.check("rename row arrow absent", not lines[2]:find("←", 1, true))
	api.nvim_win_set_cursor(win, { 2, 0 }) -- docs/a.md
	vim.api.nvim_exec_autocmds("CursorMoved", { buffer = tv.buf })
	H.wait(500, function()
		return #previews > 0
	end)
	H.check("preview follows cursor", previews[#previews] == tv.tree:find("docs/a.md"))
	feed("h")
	H.check("h → parent folder", tv:current() == tv.tree:find("docs", "dir"))
	feed(" j")
	H.check("<leader>j on folder → next sibling", tv:current() == tv.tree:find("lib/deep/one", "dir"))
	feed(" k")
	H.check("<leader>k → previous sibling", tv:current() == tv.tree:find("docs", "dir"))
	feed("l")
	H.check("l collapses folder", tv.tree.nodes[tv.tree:find("docs", "dir")].expanded == false)
	H.check("rows shrink", #api.nvim_buf_get_lines(tv.buf, 0, -1, false) == 10)
	feed("<CR>")
	H.check("<CR> expands", tv.tree.nodes[tv.tree:find("docs", "dir")].expanded == true)
	feed("o")
	H.check("o collapses folder", tv.tree.nodes[tv.tree:find("docs", "dir")].expanded == false)
	feed("o")
	H.check("o expands folder", tv.tree.nodes[tv.tree:find("docs", "dir")].expanded == true)
	api.nvim_win_set_cursor(win, { 2, 0 })
	feed("l")
	H.check("l on a file opens the diff", opened[#opened] == tv.tree:find("docs/a.md"))
	local n_opened, n_rows = #opened, api.nvim_buf_line_count(tv.buf)
	api.nvim_win_set_cursor(win, { 2, 0 })
	feed("o")
	H.check("o on a file opens the diff", #opened == n_opened + 1 and opened[#opened] == tv.tree:find("docs/a.md"))
	H.check("o adds no line", api.nvim_buf_line_count(tv.buf) == n_rows and vim.bo[tv.buf].modifiable == false)
	api.nvim_win_set_cursor(win, { 2, 0 })
	feed(" j")
	H.check("<leader>j on file → sibling of parent", tv:current() == tv.tree:find("lib/deep/one", "dir"))
	feed("ca")
	H.check("ca collapses others", tv.tree.nodes[tv.tree:find("docs", "dir")].expanded == false)
	feed("sa")
	H.check("sa expands all", tv.tree.nodes[tv.tree:find("docs", "dir")].expanded == true)
	local before = table.concat(api.nvim_buf_get_lines(tv.buf, 0, -1, false), "\n")
	feed("x")
	feed("dd")
	feed("p")
	feed("u")
	local after = table.concat(api.nvim_buf_get_lines(tv.buf, 0, -1, false), "\n")
	H.check("edit keys are no-ops", before == after)
	H.check("buffer not modifiable", vim.bo[tv.buf].modifiable == false)
	tv:destroy()
	vim.cmd("silent! only")
end)

H.test("sticky ancestor header", function()
	local many = {}
	for i = 1, 60 do
		many[#many + 1] = f(("pkg/sub/file%02d.lua"):format(i))
	end
	many[#many + 1] = f("pkg/other/z.lua")
	local tv, _, _, win = make_view(many)
	vim.cmd("resize 12")
	tv.tree.nodes[1].expanded = true
	tv:render()
	api.nvim_win_set_cursor(win, { 30, 0 })
	vim.fn.winrestview({ topline = 25 })
	tv:update_sticky()
	H.check("header shown", tv.sticky_win ~= nil and api.nvim_win_is_valid(tv.sticky_win))
	local hl = api.nvim_buf_get_lines(tv.sticky_buf, 0, -1, false)
	H.check("one row for the flattened ancestor chain", #hl >= 1 and hl[1]:find("pkg", 1, true) ~= nil, hl)
	H.check("height at most half", #hl <= 6)
	H.check("header not focusable", api.nvim_win_get_config(tv.sticky_win).focusable == false)
	api.nvim_win_set_cursor(win, { 1, 0 })
	vim.fn.winrestview({ topline = 1 })
	tv:update_sticky()
	H.check("no header at the top", tv.sticky_win == nil)
	tv:destroy()
	vim.cmd("silent! only")
end)

H.test("right-click: folders toggle in place, files open, sticky rows", function()
	local tv, _, opened, win = make_view(FILES)
	local activated = {}
	tv.on_activate = function(idx)
		activated[#activated + 1] = idx
	end
	local app = tv.tree:find("src/app.ts", "file")
	tv:goto_node(app)
	local docs = tv.tree:find("docs", "dir")
	tv:click(tv.row_of[docs])
	H.check("folder collapses", tv.tree.nodes[docs].expanded == false)
	H.check("cursor stays on its file", tv:current() == app)
	tv:click(tv.row_of[docs])
	H.check("folder expands again", tv.tree.nodes[docs].expanded == true and tv:current() == app)
	local src = tv.tree:find("src", "dir")
	tv:click(tv.row_of[src])
	H.check("collapsing the cursor's folder moves the cursor onto it", tv.tree.nodes[src].expanded == false and tv:current() == src)
	tv:click(tv.row_of[src])
	local a = tv.tree:find("docs/a.md", "file")
	tv:click(tv.row_of[a])
	H.check("file not shown yet: opened and focused (on_activate)", activated[#activated] == a and tv:current() == a)
	tv:set_previewed(a)
	tv:click(tv.row_of[a])
	H.check("file already shown: only focused (on_open)", opened[#opened] == a and #activated == 1)
	tv:click(0)
	tv:click(999)
	H.check("clicks outside the rows do nothing", #activated == 1 and #opened == 1)
	tv:destroy()
	vim.cmd("silent! only")
	-- sticky header rows: clicks pass through the float to the line under it
	local many = {}
	for i = 1, 60 do
		many[#many + 1] = f(("pkg/sub/file%02d.lua"):format(i))
	end
	many[#many + 1] = f("pkg/other/z.lua")
	tv, _, _, win = make_view(many)
	vim.cmd("resize 12")
	api.nvim_win_set_cursor(win, { 30, 0 })
	vim.fn.winrestview({ topline = 25 })
	tv:update_sticky()
	H.check("sticky header shown", tv.sticky_win ~= nil and tv._sticky_anc ~= nil and #tv._sticky_anc >= 1)
	local pinned = tv._sticky_anc[1]
	local under = tv.rows[25] -- the row hidden under the header's first row
	tv:click(25)
	H.check("the pinned folder collapses, not the row under it", tv.tree.nodes[pinned].expanded == false and (under == pinned or tv.tree.nodes[under].kind == "file"))
	tv:destroy()
	vim.cmd("silent! only")
end)

H.test("mouse wheel scrolls the tree to its end under the sticky header", function()
	-- runs in a child Neovim: WinScrolled and CursorMoved must fire by themselves
	local c = H.child()
	c.lua([[
		local tree_view = require("diff_view.tree_view")
		require("diff_view.highlights").setup()
		vim.o.mouse = "a"
		vim.o.scrolloff = 0
		local function f(p)
			return { path = p, status = " M", kind = "working", worktree = false, added = 1, removed = 0, old_sha = "a" .. p, new_sha = "b" .. p }
		end
		-- a/ b/ c/ d/ each have two children: four header rows inside d/
		local files = { f("a/x.lua"), f("a/b/y.lua"), f("a/b/c/z.lua") }
		for i = 1, 60 do
			files[#files + 1] = f(("a/b/c/d/file%02d.lua"):format(i))
		end
		local opts = vim.tbl_extend("force", require("diff_view.config").options, { icons = false, preview_debounce_ms = 10 })
		_G.tv = tree_view.new({ root = "/repo", tree = require("diff_view.tree").build(files, {}), opts = opts, on_preview = function() end, on_open = function() end })
		vim.cmd("vsplit")
		_G.win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_width(_G.win, 35)
		_G.tv:set_win(_G.win)
	]])
	local info = c.lua([[return { count = vim.api.nvim_buf_line_count(_G.tv.buf), height = vim.api.nvim_win_get_height(_G.win) }]])
	local max_top = info.count - info.height + 1
	local function snap()
		return c.lua([[
			local top = vim.fn.line("w0", _G.win)
			local header = _G.tv.sticky_win and vim.api.nvim_win_is_valid(_G.tv.sticky_win) and vim.api.nvim_win_get_height(_G.tv.sticky_win) or 0
			return { top = top, cur = vim.api.nvim_win_get_cursor(_G.win)[1], header = header }
		]])
	end
	local stuck_under = false
	for _ = 1, 30 do
		c.wheel("down", 5, 5)
		local s = snap()
		if s.header > 0 and s.cur < s.top + s.header then
			stuck_under = true
		end
	end
	local s = snap()
	H.check("wheel reaches the end of the list", s.top == max_top, { s, max_top = max_top })
	H.check("header shown with four rows", s.header == 4, s)
	H.check("cursor kept below the header", not stuck_under and s.cur >= s.top + s.header, s)
	for _ = 1, 3 do
		c.wheel("down", 5, 5)
	end
	H.check("no scrolling past the last row", snap().top == max_top, snap())
	-- k moving up into the header still scrolls the view back instead
	c.lua([[vim.api.nvim_set_current_win(_G.win)]])
	local before = snap()
	for _ = 1, before.cur - before.top + 1 do
		c.input("k")
	end
	local after = snap()
	H.check("k under the header scrolls up", after.top < before.top and after.cur >= after.top + after.header, { before, after })
	for _ = 1, 30 do
		c.wheel("up", 5, 5)
	end
	H.check("wheel back to the top: no header", snap().top == 1 and snap().header == 0, snap())
	c.stop()
end)

H.test("marks: files, folders, auto-clear", function()
	marks.clear()
	local repo = H.new_repo()
	H.write(repo, "d/a.txt", "1\n")
	H.write(repo, "d/b.txt", "1\n")
	local files = {
		{ path = "d/a.txt", status = " M", kind = "working", worktree = true, old_sha = "x1" },
		{ path = "d/b.txt", status = " M", kind = "working", worktree = true, old_sha = "x2" },
	}
	local t = tree_mod.build(files, {})
	local tv = tree_view.new({ root = repo, tree = t, opts = config.options, on_preview = function() end, on_open = function() end })
	vim.cmd("vsplit")
	local win = api.nvim_get_current_win()
	tv:set_win(win)
	api.nvim_win_set_cursor(win, { 2, 0 })
	feed("mv")
	H.check("file marked", marks.is_marked(repo, files[1]))
	H.check("folder partial", tv.mark_state[t:find("d", "dir")] == "partial")
	api.nvim_win_set_cursor(win, { 1, 0 })
	feed("mv")
	H.check("folder mark marks every file", marks.is_marked(repo, files[2]))
	H.check("folder full", tv.mark_state[t:find("d", "dir")] == "full")
	-- touch without change keeps the mark
	vim.uv.fs_utime(repo .. "/d/a.txt", 2000000000, 2000000000)
	H.check("touch keeps mark", marks.is_marked(repo, files[1]))
	-- real change clears it
	H.write(repo, "d/a.txt", "changed\n")
	vim.uv.fs_utime(repo .. "/d/a.txt", 2000000100, 2000000100)
	marks.prune(repo, files)
	H.check("content change clears mark", not marks.is_marked(repo, files[1]))
	-- different old side clears it too
	H.check("other file still marked", marks.is_marked(repo, files[2]))
	files[2].old_sha = "different"
	H.check("old side change clears mark", not marks.is_marked(repo, files[2]))
	api.nvim_win_set_cursor(win, { 1, 0 })
	feed("ma")
	H.check("ma marks all", marks.count() == 2)
	feed("mc")
	H.check("mc clears all", marks.count() == 0)
	tv:destroy()
	vim.cmd("silent! only")
end)

H.test("copy modal", function()
	local copy = require("diff_view.copy")
	local v = copy.values("/home/u/repo", "src/components/Button.tsx")
	H.check("four values", vim.deep_equal(v, {
		"src/components/Button.tsx",
		"/home/u/repo/src/components/Button.tsx",
		"Button.tsx",
		"Button",
	}), v)
	local anchor = api.nvim_get_current_win()
	local m = copy.open(anchor, "/home/u/repo", "src/components/Button.tsx", false)
	H.check("starts top-left", m.selected() == 1)
	feed("l")
	H.check("l → right", m.selected() == 2)
	feed("j")
	H.check("j → down", m.selected() == 4)
	feed("<Left>")
	H.check("<Left>", m.selected() == 3)
	feed("<Up>")
	H.check("<Up>", m.selected() == 1)
	feed("j")
	feed("<CR>")
	H.check("copied to unnamed register", vim.fn.getreg('"') == "Button.tsx", vim.fn.getreg('"'))
	H.check("modal closed", not api.nvim_win_is_valid(m.win))
	local m2 = copy.open(anchor, "/home/u/repo", "a.txt", false)
	feed("q")
	H.check("q closes without copying", not api.nvim_win_is_valid(m2.win) and vim.fn.getreg('"') == "Button.tsx")
end)

H.finish("tree")

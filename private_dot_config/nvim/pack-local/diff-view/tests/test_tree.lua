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

--- Header rows as text, and the highlight group over each character class.
local function sticky_text(tv)
	if not (tv.sticky_win and api.nvim_win_is_valid(tv.sticky_win)) then
		return nil
	end
	return api.nvim_buf_get_lines(tv.sticky_buf, 0, -1, false)
end

local function sticky_groups(tv)
	local ns = api.nvim_get_namespaces().diff_view_tree_sticky
	local out = {}
	for _, mk in ipairs(api.nvim_buf_get_extmarks(tv.sticky_buf, ns, 0, -1, { details = true })) do
		local d = mk[4]
		if not d.end_row or d.end_row == mk[2] then
			local line = api.nvim_buf_get_lines(tv.sticky_buf, mk[2], mk[2] + 1, false)[1]
			out[#out + 1] = { line:sub(mk[3] + 1, d.end_col), d.hl_group }
		end
	end
	return out
end

local function many_files()
	local many = {}
	for i = 1, 60 do
		many[#many + 1] = f(("pkg/sub/file%02d.lua"):format(i))
	end
	many[#many + 1] = f("pkg/zed/z.lua")
	many[#many + 1] = f("top.lua")
	return many
end

H.test("sticky header: the cursor row's folders as a path", function()
	-- rows: 1 pkg/, 2 sub/, 3..62 files, 63 zed/, 64 z.lua, 65 top.lua
	local tv, _, _, win = make_view(many_files())
	vim.cmd("resize 12")
	api.nvim_win_set_cursor(win, { 30, 0 })
	vim.fn.winrestview({ topline = 25 })
	tv:update_sticky()
	H.check("header shown", sticky_text(tv) ~= nil)
	H.check("one path row", vim.deep_equal(sticky_text(tv), { " pkg/sub/" }), sticky_text(tv))
	H.check("header not focusable", api.nvim_win_get_config(tv.sticky_win).focusable == false)
	H.check("names and bold slashes highlighted", vim.deep_equal(sticky_groups(tv), {
		{ "pkg", "DiffViewStickyPath" },
		{ "/", "DiffViewStickySlash" },
		{ "sub", "DiffViewStickyPath" },
		{ "/", "DiffViewStickySlash" },
	}), sticky_groups(tv))
	local slash = api.nvim_get_hl(0, { name = "DiffViewStickySlash", link = false })
	H.check("slash group is bold", slash.bold == true)
	-- the cursor's folders, not those of the top row: zed/ is on screen, pkg/ is not
	local z = tv.tree:find("pkg/zed/z.lua", "file")
	api.nvim_win_set_cursor(win, { tv.row_of[z], 0 })
	vim.fn.winrestview({ topline = 58 })
	tv:update_sticky()
	H.check("every folder of the cursor row, even one on screen", vim.deep_equal(sticky_text(tv), { " pkg/zed/" }), sticky_text(tv))
	-- a top-level row has no folders: the header stays, blank
	local top = tv.tree:find("top.lua", "file")
	api.nvim_win_set_cursor(win, { tv.row_of[top], 0 })
	vim.fn.winrestview({ topline = 58 })
	tv:update_sticky()
	H.check("top-level cursor row: blank header", vim.deep_equal(sticky_text(tv), { " " }), sticky_text(tv))
	-- every folder on screen, at the top of the list: still shown, over a blank row
	-- above the first one, so the first row is not hidden
	api.nvim_win_set_cursor(win, { 5, 0 })
	vim.fn.winrestview({ topline = 1, topfill = 0 })
	tv:update_sticky()
	local v = vim.fn.winsaveview()
	H.check("header at the top of the list", vim.deep_equal(sticky_text(tv), { " pkg/sub/" }), sticky_text(tv))
	H.check("over a blank row above the first: row 1 stays visible", v.topline == 1 and v.topfill == 1, v)
	api.nvim_win_set_cursor(win, { 1, 0 })
	tv:update_sticky()
	v = vim.fn.winsaveview()
	H.check("cursor on row 1: just below the header", v.topline == 1 and v.topfill == 1 and vim.deep_equal(sticky_text(tv), { " " }), v)
	-- the cursor moved up under the header (k): the view scrolls back instead
	api.nvim_win_set_cursor(win, { 31, 0 })
	vim.fn.winrestview({ topline = 30 })
	tv:update_sticky()
	api.nvim_win_set_cursor(win, { 30, 0 })
	tv:update_sticky()
	H.check("cursor kept below the header", vim.fn.line("w0") == 29 and api.nvim_win_get_cursor(win)[1] == 30 and #sticky_text(tv) == 1, { vim.fn.line("w0"), api.nvim_win_get_cursor(win)[1] })
	tv:destroy()
	vim.cmd("silent! only")
	-- a flattened folder chain is one node but shows as a path of its folders
	local chain = {}
	for i = 1, 20 do
		chain[i] = f(("lib/deep/one/f%02d.lua"):format(i))
	end
	local t = tree_mod.build(chain, { flatten_dirs = true })
	local tv2 = tree_view.new({ root = "/repo", tree = t, opts = vim.tbl_extend("force", config.options, { icons = false }) })
	vim.cmd("vsplit")
	local win2 = api.nvim_get_current_win()
	api.nvim_win_set_width(win2, 35)
	tv2:set_win(win2)
	vim.cmd("resize 12")
	api.nvim_win_set_cursor(win2, { 10, 0 })
	vim.fn.winrestview({ topline = 5 })
	tv2:update_sticky()
	H.check("folder chain as a path", vim.deep_equal(sticky_text(tv2), { " lib/deep/one/" }), sticky_text(tv2))
	tv2:destroy()
	vim.cmd("silent! only")
end)

H.test("sticky header: the whole path, as tall as it needs; the cursor scrolled out from under it", function()
	-- a path that needs two header rows in 35 columns: lib/very_long_folder_name/ +
	-- another_long_folder_name/third/
	local files = {}
	for _, d in ipairs({ "lib/very_long_folder_name", "lib/very_long_folder_name/another_long_folder_name", "lib/very_long_folder_name/another_long_folder_name/third" }) do
		files[#files + 1] = f(d .. "/zz.lua")
	end
	for i = 1, 40 do
		files[#files + 1] = f(("lib/very_long_folder_name/another_long_folder_name/third/f%02d.lua"):format(i))
	end
	for i = 1, 15 do
		files[#files + 1] = f(("zfolder/g%02d.lua"):format(i))
	end
	-- rows: 1 lib/very_long_folder_name/ (one folder chain), 2 another_long_folder_name/,
	-- 3 third/, 4..43 f01..f40, 44 third/zz.lua, 45 another…/zz.lua, 46 very_long…/zz.lua
	local tv, _, _, win = make_view(files)
	vim.cmd("resize 12")
	local FULL = { " lib/very_long_folder_name/", " another_long_folder_name/third/" }
	local function state()
		return { top = vim.fn.line("w0"), cur = api.nvim_win_get_cursor(win)[1], rows = sticky_text(tv) }
	end
	local function move(row)
		api.nvim_win_set_cursor(win, { row, 0 })
		tv:update_sticky()
		return state()
	end
	api.nvim_win_set_cursor(win, { 20, 0 })
	vim.fn.winrestview({ topline = 15 })
	tv:update_sticky()
	H.check("whole path on two rows", vim.deep_equal(state().rows, FULL), state())
	-- k up to the border: the list stays
	local s
	for row = 19, 17, -1 do
		s = move(row)
	end
	H.check("k down to the border: not scrolled", s.top == 15 and s.cur == 17 and vim.deep_equal(s.rows, FULL), s)
	-- k at the border: one row per press, the cursor stays the first row below it
	s = move(16)
	H.check("k at the border: one row", s.top == 14 and s.cur == 16 and vim.deep_equal(s.rows, FULL), s)
	s = move(15)
	H.check("k again: one more row", s.top == 13 and s.cur == 15 and vim.deep_equal(s.rows, FULL), s)
	-- j away from the border: the list stays
	s = move(16)
	H.check("j: not scrolled", s.top == 13 and s.cur == 16 and vim.deep_equal(s.rows, FULL), s)
	-- k onto a row whose path needs one more row, from right below the header: the cursor
	-- lands on the second row from the bottom of the taller header, so two rows of scroll
	local LONG2 = { " lib/very_long_folder_name/", " another_long_folder_name/" }
	api.nvim_win_set_cursor(win, { 46, 0 })
	vim.fn.winrestview({ topline = 45 })
	tv:update_sticky()
	s = state()
	H.check("one-row path: one-row header", s.top == 45 and s.cur == 46 and vim.deep_equal(s.rows, { " lib/very_long_folder_name/" }), s)
	s = move(45)
	H.check("k under the taller header: scrolled until the cursor is out (two rows)", s.top == 43 and s.cur == 45 and vim.deep_equal(s.rows, LONG2), s)
	-- shorter again (j): rows are uncovered, the list stays
	s = move(46)
	H.check("j to a shorter path: not scrolled", s.top == 43 and vim.deep_equal(s.rows, { " lib/very_long_folder_name/" }), s)
	-- from a row below the header: the taller header covers only the cursor's row: one row
	api.nvim_win_set_cursor(win, { 46, 0 })
	vim.fn.winrestview({ topline = 44 })
	tv:update_sticky()
	s = move(45)
	H.check("k under the bottom row of the taller header: one row", s.top == 43 and s.cur == 45 and vim.deep_equal(s.rows, LONG2), s)
	-- a top-level row: one blank row
	s = move(47)
	H.check("top-level row: one blank row", vim.deep_equal(s.rows, { " " }), s)
	-- a jump up onto the first row (gg, <leader>k, a picked file): room for the whole path
	api.nvim_win_set_cursor(win, { 40, 0 })
	vim.fn.winrestview({ topline = 35 })
	tv:update_sticky()
	api.nvim_win_set_cursor(win, { 25, 0 })
	vim.fn.winrestview({ topline = 25 })
	tv:update_sticky()
	s = state()
	H.check("jump: scrolled for the whole path", s.cur == 25 and s.top == 23 and vim.deep_equal(s.rows, FULL), s)
	-- the view scrolled (CTRL-E) and left the cursor under the header: the cursor moves
	vim.fn.winrestview({ topline = 25 })
	tv:update_sticky()
	s = state()
	H.check("view scrolled: the cursor goes below the header", s.top == 25 and s.cur == 27 and vim.deep_equal(s.rows, FULL), s)
	-- the top of the list: the header sits on blank rows above row 1
	local function view()
		local v = vim.fn.winsaveview()
		return { top = v.topline, fill = v.topfill, cur = v.lnum, rows = sticky_text(tv) }
	end
	api.nvim_win_set_cursor(win, { 2, 0 }) -- another_long_folder_name/: lib/very_long_folder_name/
	vim.fn.winrestview({ topline = 1, topfill = 0 })
	tv:update_sticky()
	local v = view()
	H.check("top: one blank row above row 1 for a one-row header", v.top == 1 and v.fill == 1 and #v.rows == 1, v)
	-- j into a two-row path: the header grows over row 1 (the cursor is not under it)
	api.nvim_win_set_cursor(win, { 3, 0 })
	tv:update_sticky()
	v = view()
	H.check("top: growing over row 1, not scrolled", v.top == 1 and v.fill == 1 and v.cur == 3 and #v.rows == 2, v)
	-- k back to the one-row path: the list does not move up; the header keeps a blank row
	api.nvim_win_set_cursor(win, { 2, 0 })
	tv:update_sticky()
	v = view()
	H.check("top: shorter path, nothing moves", v.top == 1 and v.fill == 1 and vim.deep_equal(v.rows, { " lib/very_long_folder_name/" }), v)
	-- gg from below: the header gets all the blank rows it needs, row 1 stays visible
	api.nvim_win_set_cursor(win, { 30, 0 })
	vim.fn.winrestview({ topline = 25 })
	tv:update_sticky()
	api.nvim_win_set_cursor(win, { 3, 0 })
	vim.fn.winrestview({ topline = 1, topfill = 0 })
	tv:update_sticky()
	v = view()
	H.check("top, arrived with a two-row path: two blank rows above row 1", v.top == 1 and v.fill == 2 and #v.rows == 2, v)
	api.nvim_win_set_cursor(win, { 2, 0 })
	tv:update_sticky()
	v = view()
	H.check("then a one-row path: the header keeps the shown blank rows", v.top == 1 and v.fill == 2 and #v.rows == 2 and v.rows[2] == " ", v)
	tv:destroy()
	vim.cmd("silent! only")
end)

H.test("sticky header: path layout", function()
	local function parts(...)
		local out = {}
		for i, name in ipairs({ ... }) do
			out[i] = { text = name, idx = i }
		end
		return out
	end
	local p = parts("src", "page", "app", "customer", "pay")
	local one = tree_view.path_layout(p, 40, 3)
	H.check("fits on one row", vim.deep_equal(one.lines, { " src/page/app/customer/pay/" }), one.lines)
	H.check("columns map to folders", vim.deep_equal(one.segs[1][1], { 1, 4, 1 }) and vim.deep_equal(one.segs[1][2], { 4, 5, 1 }) and one.segs[1][#one.segs[1]][3] == 5, one.segs)
	local wrapped = tree_view.path_layout(p, 15, 3)
	H.check("wraps after slashes", vim.deep_equal(wrapped.lines, { " src/page/app/", " customer/pay/" }), wrapped.lines)
	for _, l in ipairs(wrapped.lines) do
		H.check("row within the width: " .. l, api.nvim_strwidth(l) <= 14)
	end
	local cut = tree_view.path_layout(p, 14, 2)
	H.check("too many rows: outermost folders drop behind …/", vim.deep_equal(cut.lines, { " …/customer/", " pay/" }), cut.lines)
	H.check("… maps to the last folder it hides", cut.segs[1][1][3] == 3)
	local one_row = tree_view.path_layout(p, 15, 1)
	H.check("one row: the folders nearest the file", vim.deep_equal(one_row.lines, { " …/pay/" }), one_row.lines)
	local long = tree_view.path_layout(parts("averyveryverylongname", "x"), 10, 3)
	H.check("a name wider than a row is cut over rows", table.concat(long.lines, "|") == " averyver| yverylon| gname/x/", long.lines)
	local after = tree_view.path_layout(parts("a", "b", "and_more_folders_to_go_for_a_long_title", "x"), 35, 2)
	H.check("a name wider than a row starts on the row it follows", vim.deep_equal(after.lines, { " a/b/and_more_folders_to_go_for_a_", " long_title/x/" }), after.lines)
	H.check("nothing to show", tree_view.path_layout({}, 30, 3) == nil and tree_view.path_layout(p, 30, 0) == nil)
	local wide = tree_view.path_layout(parts("dossier_été", "日本"), 40, 1)
	H.check("multibyte names", wide.lines[1] == " dossier_été/日本/" and wide.segs[1][3][1] == 13 and wide.segs[1][3][2] == 17, wide)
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
	-- the sticky header: clicks pass through the float to the line under it and map
	-- to the folder name at the clicked column
	tv, _, _, win = make_view(many_files())
	vim.cmd("resize 12")
	local pkg, sub = tv.tree:find("pkg", "dir"), tv.tree:find("pkg/sub", "dir")
	local function show()
		api.nvim_win_set_cursor(win, { 30, 0 })
		vim.fn.winrestview({ topline = 25 })
		tv:update_sticky()
		return sticky_text(tv)
	end
	H.check("sticky header shown", vim.deep_equal(show(), { " pkg/sub/" }), sticky_text(tv))
	tv:click(25, 7) -- " pkg/sub": window column 7 is on "sub"
	H.check("the clicked folder collapses, the cursor moves onto it", tv.tree.nodes[sub].expanded == false and tv:current() == sub, tv:current())
	H.check("its row is in view", vim.fn.line("w0") <= tv.row_of[sub])
	tv:click(tv.row_of[sub])
	show()
	tv:click(25, 2) -- on "pkg"
	H.check("the outer folder collapses from its name", tv.tree.nodes[pkg].expanded == false and tv:current() == pkg)
	tv:click(tv.row_of[pkg])
	show()
	tv:click(25, 5) -- on the slash after "pkg": the folder before it
	H.check("a slash maps to the folder before it", tv.tree.nodes[pkg].expanded == false)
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
		-- a/ b/ c/ d/ each have two children (not flattened): the header inside d/ is
		-- one path row, a/b/c/d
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
	H.check("header shown: one path row", s.header == 1 and c.lua([[return vim.api.nvim_buf_get_lines(_G.tv.sticky_buf, 0, -1, false)[1] ]]) == " a/b/c/d/", s)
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
	local last = c.lua([[local v = vim.fn.winsaveview(); return { top = v.topline, fill = v.topfill, cur = v.lnum }]])
	H.check("wheel back to the top: the header over the blank row above row 1", last.top == 1 and last.fill == snap().header and snap().header == 1, { last, snap() })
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
	-- labels, and each label dimmed from its first letter: the left values are long
	-- enough to be shortened with "…" (3 bytes, 1 cell), which shifts their line's bytes
	local deep = ("very_long_folder_name/"):rep(5) .. "a_rather_long_component_file_name_here.tsx"
	local m3 = copy.open(anchor, "/home/u/repo", deep, false)
	local lines = api.nvim_buf_get_lines(m3.buf, 0, -1, false)
	H.check("left values shortened", lines[2]:find("…", 1, true) ~= nil and lines[5]:find("…", 1, true) ~= nil, lines)
	local ns = api.nvim_get_namespaces().diff_view_copy
	local label_cells = {}
	for _, mk in ipairs(api.nvim_buf_get_extmarks(m3.buf, ns, 0, -1, { details = true })) do
		if mk[4].hl_group == "DiffViewDim" then
			local line = lines[mk[2] + 1]
			label_cells[#label_cells + 1] = vim.trim(line:sub(mk[3] + 1, mk[4].end_col))
		end
	end
	table.sort(label_cells)
	H.check("labels dimmed whole", vim.deep_equal(label_cells, { "Absolute", "Name, no .ext", "Name, with .ext", "Relative" }), label_cells)
	m3.close()
end)

H.finish("tree")

-- `<leader>/` help modal: content per session context, layout, window and keys:
-- nvim --clean --headless -l pack-local/diff-view/tests/test_help.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
vim.g.mapleader = " "
vim.o.columns, vim.o.lines = 120, 40
require("diff_view.highlights").setup()
local help = require("diff_view.help")

local function ids(content)
	return vim.tbl_map(function(g)
		return g.id
	end, content.keys)
end

local function cmds(content)
	local out = {}
	for _, g in ipairs(content.commands) do
		for _, r in ipairs(g.rows) do
			out[#out + 1] = r.cmd
		end
	end
	return out
end

local function has_lhs(content, lhs)
	for _, g in ipairs(content.keys) do
		for _, r in ipairs(g.rows) do
			if r[1] == lhs then
				return true
			end
		end
	end
	return false
end

H.test("content: commit session, cursor in the tree", function()
	local c = help.content({ kind = "commit", view = "single", panel = "tree", editable = true, panels = { "Files", "diff" } })
	H.check("this panel first, then every panel", vim.deep_equal(ids(c), { "tree", "panel", "diff", "deleted" }), ids(c))
	H.check("first group marked as this panel", c.keys[1].here == true and not c.keys[2].here)
	H.check("<leader>ff listed", has_lhs(c, "<leader>ff"))
	H.check("panel numbers in the hint", c.keys[2].rows[2][3] == "1 Files · 2 diff", c.keys[2].rows[2])
	H.check("keys first, then commands", #c.commands == 2 and c.commands[1].title == "This session")
	H.check("commit commands", vim.deep_equal(cmds(c), { "DView", "DInfo", "DNow", "DSingle", "DCmp", "DWork", "DEnd", "DiffToggle", "DiffCommit", "DiffConflict", "DiffLog", "DiffViewInfo", "DiffViewBuild" }), cmds(c))
	H.check(":dview hint shows the current view", c.commands[1].rows[1][3] == "now: single")
end)

H.test("content: other contexts", function()
	local c = help.content({ kind = "commit", view = "single", panel = "diff", editable = true })
	H.check("diff pane: its keys and the deleted lines first", vim.deep_equal(ids(c), { "diff", "deleted", "panel", "tree" }), ids(c))
	H.check("both marked as this panel", c.keys[1].here and c.keys[2].here)
	c = help.content({ kind = "commit", view = "multiple", panel = "diff", editable = true })
	H.check("multi view: no deleted-lines keys", not vim.tbl_contains(ids(c), "deleted"), ids(c))
	c = help.content({ kind = "commit", view = "single", panel = "diff", editable = false })
	H.check("read-only comparison: no deleted-lines keys", not vim.tbl_contains(ids(c), "deleted"))
	c = help.content({ kind = "commit", view = "single", panel = "pane", editable = true })
	H.check("folder summary: every panel first", ids(c)[1] == "panel" and not c.keys[1].here, ids(c))
	c = help.content({ kind = "conflict", view = "multiple", panel = "conflict" })
	H.check("conflict: conflict keys first, no diff/log groups", vim.deep_equal(ids(c), { "conflict", "panel", "tree" }), ids(c))
	H.check("conflict: no <leader>ff", not has_lhs(c, "<leader>ff"))
	H.check("conflict: no :dnow / :dcmp / :dwork", not vim.tbl_contains(cmds(c), "DNow") and not vim.tbl_contains(cmds(c), "DCmp"))
	c = help.content({ kind = "log", view = "single", panel = "log" })
	H.check("history: history keys first, no tree", vim.deep_equal(ids(c), { "log", "panel", "diff" }), ids(c))
end)

H.test("render: headings, groups, aligned columns, hints", function()
	local c = help.content({ kind = "commit", view = "single", panel = "tree", editable = true, panels = { "Files", "diff" } })
	local r = help.render(c, 90)
	H.check("starts with Keybinds", r.lines[1] == " Keybinds")
	local cmd_row
	for i, l in ipairs(r.lines) do
		if l == " Commands" then
			cmd_row = i
		end
	end
	H.check("Commands below every key group", cmd_row and cmd_row > r.heads[#c.keys] + 1, { cmd_row, r.heads })
	H.check("one head per group", #r.heads == #c.keys + #c.commands)
	for _, h in ipairs(r.heads) do
		if api.nvim_strwidth(r.lines[h + 1]) ~= 90 then
			H.check("group rule fills the width", false, r.lines[h + 1])
		end
	end
	H.check("this-panel label", r.lines[r.heads[1] + 1]:find("(this panel)", 1, true) ~= nil)
	-- descriptions start in one column
	local cols = {}
	for _, l in ipairs(r.lines) do
		local lhs, gap = l:match("^   (%S.-)(%s%s+)%S")
		if lhs then
			cols[api.nvim_strwidth("   " .. lhs .. gap)] = true
		end
	end
	H.check("descriptions aligned", vim.tbl_count(cols) == 1, cols)
	local groups = {}
	for _, h in ipairs(r.hls) do
		groups[h[4]] = (groups[h[4]] or 0) + 1
	end
	H.check("keys, hints, titles and groups highlighted", groups.DiffViewHelpKey and groups.DiffViewHelpHint and groups.DiffViewHelpTitle == 2 and groups.DiffViewHelpGroup == #r.heads, groups)
	local hint_ok = false
	for _, l in ipairs(r.lines) do
		if l:find("copy the path — relative", 1, true) then
			hint_ok = true
		end
	end
	H.check("hint after the description", hint_ok)
end)

H.test("window: modal, keys, close", function()
	local origin = api.nvim_get_current_win()
	local ctx = { kind = "commit", view = "single", panel = "tree", editable = true, panels = { "Files", "diff" }, title = "diff-view · test" }
	help.open(ctx)
	local st = help._state()
	H.check("open and focused", help.is_open() and api.nvim_get_current_win() == st.win)
	local cfg = api.nvim_win_get_config(st.win)
	H.check("editor-centred float with a title", cfg.relative == "editor" and cfg.title[1][1] == " diff-view · test ", cfg.title)
	local w, h = api.nvim_win_get_width(st.win), api.nvim_win_get_height(st.win)
	H.check("fits the editor", w <= vim.o.columns - 4 and h <= vim.o.lines - 4, { w, h })
	H.check("read-only", vim.bo[st.buf].modifiable == false)
	api.nvim_feedkeys(api.nvim_replace_termcodes(" j", true, true, true), "mx", false)
	H.check("<leader>j: next group", api.nvim_win_get_cursor(st.win)[1] == st.heads[1] + 1, api.nvim_win_get_cursor(st.win))
	api.nvim_feedkeys(api.nvim_replace_termcodes(" j", true, true, true), "mx", false)
	H.check("<leader>j again", api.nvim_win_get_cursor(st.win)[1] == st.heads[2] + 1)
	api.nvim_feedkeys(api.nvim_replace_termcodes(" k", true, true, true), "mx", false)
	H.check("<leader>k: previous group", api.nvim_win_get_cursor(st.win)[1] == st.heads[1] + 1)
	api.nvim_feedkeys("x", "mx", false)
	H.check("edit keys do nothing", vim.bo[st.buf].modified == false and help.is_open())
	api.nvim_feedkeys("q", "mx", false)
	H.check("q closes and returns", not help.is_open() and api.nvim_get_current_win() == origin)
	help.open(ctx)
	api.nvim_feedkeys(api.nvim_replace_termcodes(" /", true, true, true), "mx", false)
	H.check("<leader>/ closes it again", not help.is_open())
	help.open(ctx)
	api.nvim_feedkeys(api.nvim_replace_termcodes("<Esc>", true, true, true), "mx", false)
	H.check("<Esc> closes", not help.is_open())
	help.open(ctx)
	local buf = help._state().buf
	api.nvim_set_current_win(origin)
	H.wait(200, function()
		return not help.is_open()
	end)
	H.check("leaving the window closes it", not help.is_open() and not api.nvim_buf_is_valid(buf))
	help.toggle(ctx)
	H.check("toggle opens", help.is_open())
	help.toggle(ctx)
	H.check("toggle closes", not help.is_open())
end)

H.finish("help")

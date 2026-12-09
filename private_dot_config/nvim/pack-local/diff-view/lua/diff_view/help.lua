-- `<leader>/` in a session: a modal with the keys that work here (the current panel's
-- group first), then the commands available in this session, each with a short hint
-- (specs/help.md). Content is plain data so tests can check every listed key is
-- really mapped and every listed command exists.
local api = vim.api
local util = require("diff_view.util")

local M = {}

local ns = api.nvim_create_namespace("diff_view_help")
---@type { win: integer, buf: integer, heads: integer[], origin: integer }|nil
local state

----------------------------------------------------------------------------------------
-- Content
----------------------------------------------------------------------------------------

-- Row: { lhs, desc, hint?, keys = { session mappings behind it }?, cmd = "Command"? }
local function tree_rows()
	return {
		{ "j / k", "move; the main area shows the row under the cursor", "a folder shows its summary" },
		{ "<CR> / l / o", "folder: expand or collapse · file: focus the diff", keys = { "<CR>", "l", "o", "<Right>" } },
		{ "right-click", "folder: expand or collapse · file: open it", "works from any panel", keys = { "<RightMouse>" } },
		{ "h", "jump to the parent folder", keys = { "h", "<Left>" } },
		{ "<leader>j / <leader>k", "next / previous sibling", "on a file: its folder's siblings", keys = { "<leader>j", "<leader>k" } },
		{ "ca", "collapse every other folder", "keeps this one as it is", keys = { "ca" } },
		{ "sa", "expand every folder", keys = { "sa" } },
		{ "y", "copy the path", "relative, absolute, name, name without extension", keys = { "y" } },
		{ "mv / md", "mark / unmark as read", "on a folder: every file in it", keys = { "mv", "md" } },
		{ "ma / mc", "mark every file / clear all marks", keys = { "ma", "mc" } },
	}
end

local function log_rows()
	return {
		{ "j / k", "move; the diff follows the commit under the cursor" },
		{ "<leader>j / <leader>k", "older / newer commit", keys = { "<leader>j", "<leader>k" } },
		{ "<CR> / l", "focus the diff", keys = { "<CR>", "l", "<Right>" } },
	}
end

local function diff_rows()
	return {
		{ "<leader>j / <leader>k", "next / previous change", 'stays at the ends: "No more changes"', keys = { "<leader>j", "<leader>k" } },
	}
end

local function deleted_rows()
	return {
		{ "j / k", "next to a deleted block: step into its lines", "read-only: move, v, y and / work", keys = { "j", "k" } },
		{ "q / <Esc>", "back to your file", "or move past either end" },
	}
end

local function conflict_rows()
	return {
		{ "<leader>j / <leader>k", "next / previous conflict", keys = { "<leader>j", "<leader>k" } },
		{ "<leader>ao", "accept ours", keys = { "<leader>ao" } },
		{ "<leader>at", "accept theirs", keys = { "<leader>at" } },
		{ "<leader>ab", "accept both", "each accept is one undo step", keys = { "<leader>ab" } },
	}
end

local function panel_rows(ctx)
	local names = {}
	for i, n in ipairs(ctx.panels or {}) do
		names[#names + 1] = i .. " " .. n
	end
	local rows = {
		{ "<C-s>", "open / close the side menu", "reopens on the file shown", keys = { "<C-s>" } },
		{ "<leader>1 … <leader>9", "focus a panel", #names > 0 and table.concat(names, " · ") or nil, keys = { "<leader>1", "<leader>2" } },
	}
	if ctx.kind == "commit" then
		rows[#rows + 1] = { "<leader>ff", "find a changed file", "lists only the files in the tree", keys = { "<leader>ff" } }
		rows[#rows + 1] = { "<leader>fg", "search the changed files", "old and new text: added, deleted and unchanged lines · <a-r> regex on/off", keys = { "<leader>fg" } }
	end
	rows[#rows + 1] = { "<leader>/", "this help", "q / <Esc> close it", keys = { "<leader>/" } }
	return rows
end

local function session_commands(ctx)
	local rows = {
		{ ":dview single|multiple", "one pane, or old and new side by side", "now: " .. (ctx.view or "single"), cmd = "DView" },
		{ ":dinfo", "branch and commit info", "<leader>j / <leader>k sections · q closes", cmd = "DInfo" },
	}
	if ctx.kind == "commit" then
		vim.list_extend(rows, {
			{ ":dnow", "HEAD against its parent", cmd = "DNow" },
			{ ":dsingle [commit|branch]", "one commit against its parent", "no argument: pick from the commits, newest first", cmd = "DSingle" },
			{ ":dcmp <old> <new>", "compare two revisions", "Tab completes branches, tags and recent commits", cmd = "DCmp" },
			{ ":dwork", "back to the working changes", cmd = "DWork" },
		})
	end
	rows[#rows + 1] = { ":dend", "end the session", "forgets marks; :diffToggle keeps them", cmd = "DEnd" }
	return rows
end

local function global_commands()
	return {
		{ ":diffToggle", "hide / restore this session", cmd = "DiffToggle" },
		{ ":diffCommit [work|now]", "review changes", "work (default): uncommitted · now: HEAD against its parent", cmd = "DiffCommit" },
		{ ":diffConflict", "resolve merge conflicts", cmd = "DiffConflict" },
		{ ":diffLog", "history of the current file", cmd = "DiffLog" },
		{ ":DiffViewInfo", "diff backend and connector renderer in use", cmd = "DiffViewInfo" },
		{ ":DiffViewBuild", "build the Rust core", "offline; keeps only the stripped library", cmd = "DiffViewBuild" },
	}
end

local KEY_GROUPS = {
	{ id = "tree", title = "File tree", rows = tree_rows },
	{ id = "log", title = "History list", rows = log_rows },
	{ id = "diff", title = "Diff panes", rows = diff_rows },
	{ id = "deleted", title = "Deleted lines (your file, single view)", rows = deleted_rows },
	{ id = "conflict", title = "Conflict panes", rows = conflict_rows },
	{ id = "panel", title = "Every panel", rows = panel_rows },
}

local function applies(id, ctx)
	if id == "tree" then
		return ctx.kind ~= "log"
	elseif id == "log" then
		return ctx.kind == "log"
	elseif id == "diff" then
		return ctx.kind ~= "conflict"
	elseif id == "deleted" then
		return ctx.kind ~= "conflict" and ctx.view == "single" and ctx.editable == true
	elseif id == "conflict" then
		return ctx.kind == "conflict"
	end
	return true
end

--- What the modal lists for a session context. Pure.
--- ctx = { kind = "commit"|"conflict"|"log", view = "single"|"multiple",
---         panel = "tree"|"log"|"diff"|"conflict"|"pane", editable?: boolean,
---         panels?: string[] (panel names in number order) }
--- Returns { keys = { { id, title, here, rows } }, commands = { { title, rows } } }.
function M.content(ctx)
	local groups = {}
	for _, g in ipairs(KEY_GROUPS) do
		if applies(g.id, ctx) then
			groups[#groups + 1] = { id = g.id, title = g.title, rows = g.rows(ctx) }
		end
	end
	-- the panel the cursor is in first (with its deleted-lines keys), then every panel
	local here = { [ctx.panel or ""] = 1, panel = 3 }
	if ctx.panel == "diff" then
		here.deleted = 2
	end
	for i, g in ipairs(groups) do
		g.order = here[g.id] or (10 + i)
		g.here = g.id == ctx.panel or (g.id == "deleted" and ctx.panel == "diff")
	end
	table.sort(groups, function(a, b)
		return a.order < b.order
	end)
	return {
		keys = groups,
		commands = {
			{ title = "This session", rows = session_commands(ctx) },
			{ title = "Any time", rows = global_commands() },
		},
	}
end

----------------------------------------------------------------------------------------
-- Rendering
----------------------------------------------------------------------------------------

local function dw(s)
	return api.nvim_strwidth(s)
end

--- Lines and highlights for `content` in a modal `width` columns wide. Pure.
--- Returns { lines, hls = { { row, start_col, end_col, group } }, heads (0-based
--- rows of group titles), keycol (display width of the key column) }.
function M.render(content, width)
	local keycol = 0
	for _, part in ipairs({ content.keys, content.commands }) do
		for _, g in ipairs(part) do
			for _, r in ipairs(g.rows) do
				keycol = math.max(keycol, dw(r[1]))
			end
		end
	end
	keycol = math.min(keycol, math.max(8, math.floor(width / 3)))
	local lines, hls, heads = {}, {}, {}
	local function add(text, spans)
		lines[#lines + 1] = text
		for _, s in ipairs(spans or {}) do
			hls[#hls + 1] = { #lines - 1, s[1], s[2], s[3] }
		end
	end
	local function heading(text)
		add(" " .. text, { { 1, 1 + #text, "DiffViewHelpTitle" } })
	end
	local function group(title, here)
		local label = "── " .. title .. (here and "  (this panel) " or " ")
		local fill = math.max(0, width - 1 - dw(label))
		local text = " " .. label .. string.rep("─", fill)
		heads[#heads + 1] = #lines
		local spans = { { 1, #text, "DiffViewHelpGroup" } }
		if here then
			local s = text:find("(this panel)", 1, true)
			spans[#spans + 1] = { s - 1, s - 1 + #"(this panel)", "DiffViewHelpHere" }
		end
		add(text, spans)
	end
	local function row(r)
		local lhs = r[1]
		local pad = math.max(1, keycol - dw(lhs) + 2)
		local text = "   " .. lhs .. string.rep(" ", pad)
		local spans = { { 3, 3 + #lhs, "DiffViewHelpKey" } }
		text = text .. r[2]
		if r[3] then
			local s = #text + 1
			text = text .. " — " .. r[3]
			spans[#spans + 1] = { s, #text, "DiffViewHelpHint" }
		end
		add(text, spans)
	end
	heading("Keybinds")
	for i, g in ipairs(content.keys) do
		if i > 1 then
			add("")
		end
		group(g.title, g.here)
		for _, r in ipairs(g.rows) do
			row(r)
		end
	end
	add("")
	heading("Commands")
	for i, g in ipairs(content.commands) do
		if i > 1 then
			add("")
		end
		group(g.title, false)
		for _, r in ipairs(g.rows) do
			row(r)
		end
	end
	return { lines = lines, hls = hls, heads = heads, keycol = keycol }
end

----------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------

local NOOP_N = { "i", "a", "o", "I", "A", "O", "c", "C", "s", "S", "x", "X", "d", "D", "p", "P", "r", "R", "J", "u", "<C-r>" }

function M.is_open()
	return state ~= nil and api.nvim_win_is_valid(state.win)
end

function M.close()
	local s = state
	state = nil
	pcall(api.nvim_del_augroup_by_name, "diff_view_help")
	if not s then
		return
	end
	if api.nvim_win_is_valid(s.win) then
		pcall(api.nvim_win_close, s.win, true)
	end
	if api.nvim_buf_is_valid(s.buf) then
		pcall(api.nvim_buf_delete, s.buf, { force = true })
	end
	if s.origin and api.nvim_win_is_valid(s.origin) then
		pcall(api.nvim_set_current_win, s.origin)
	end
end

local function jump(dir)
	if not M.is_open() then
		return
	end
	local cur = api.nvim_win_get_cursor(state.win)[1] - 1
	local target
	for _, h in ipairs(state.heads) do
		if dir > 0 and h > cur and not target then
			target = h
		elseif dir < 0 and h < cur then
			target = h
		end
	end
	if target then
		api.nvim_win_set_cursor(state.win, { target + 1, 0 })
		api.nvim_win_call(state.win, function()
			vim.cmd("normal! zt")
		end)
	end
end

--- Open the modal for `ctx` (see M.content) plus ctx.title (window title).
function M.open(ctx)
	M.close()
	local origin = api.nvim_get_current_win()
	local cols, rows = vim.o.columns, vim.o.lines - vim.o.cmdheight
	local width = math.max(30, math.min(cols - 6, 100))
	local r = M.render(M.content(ctx), width)
	local longest = 0
	for _, l in ipairs(r.lines) do
		longest = math.max(longest, dw(l))
	end
	width = math.max(30, math.min(width, longest + 1))
	-- group rules fill the final width
	r = M.render(M.content(ctx), width)
	local buf = util.scratch("diff-view help")
	util.set_lines(buf, r.lines)
	for _, h in ipairs(r.hls) do
		pcall(api.nvim_buf_set_extmark, buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4], priority = 90 })
	end
	local max_h = math.max(3, rows - 6)
	local height = math.min(#r.lines, max_h)
	local function place(h)
		return {
			relative = "editor",
			width = width,
			height = h,
			row = math.max(0, math.floor((rows - h) / 2) - 1),
			col = math.max(0, math.floor((cols - width) / 2) - 1),
		}
	end
	local cfg = place(height)
	cfg.border = "rounded"
	cfg.title = " " .. util.sanitize(ctx.title or "Keys & commands") .. " "
	cfg.title_pos = "center"
	cfg.footer = " q close · <leader>j / <leader>k next / previous group "
	cfg.footer_pos = "center"
	cfg.style = "minimal"
	cfg.zindex = 60
	local win = api.nvim_open_win(buf, true, cfg)
	local wo = vim.wo[win]
	wo.wrap = true
	wo.linebreak = true
	wo.breakindent = true
	wo.breakindentopt = "shift:" .. (r.keycol + 2)
	wo.list = false
	wo.spell = false
	wo.cursorline = false
	wo.scrolloff = 0
	wo.winfixbuf = true
	-- fit the height to the wrapped text
	local ok, th = pcall(api.nvim_win_text_height, win, {})
	if ok and th and th.all and th.all ~= height then
		api.nvim_win_set_config(win, place(math.min(th.all, max_h)))
	end
	local function map(modes, lhs, rhs, desc)
		vim.keymap.set(modes, lhs, rhs, { buffer = buf, nowait = true, silent = true, desc = desc })
	end
	for _, k in ipairs(NOOP_N) do
		map("n", k, "<Nop>")
	end
	for lhs, rhs in pairs({ j = "gj", k = "gk", ["<Down>"] = "gj", ["<Up>"] = "gk" }) do
		map({ "n", "x" }, lhs, rhs)
	end
	map("n", "q", M.close, "Close help")
	map("n", "<Esc>", M.close, "Close help")
	map("n", "<leader>/", M.close, "Close help")
	map("n", "<leader>j", function()
		jump(1)
	end, "Next group")
	map("n", "<leader>k", function()
		jump(-1)
	end, "Previous group")
	local group = api.nvim_create_augroup("diff_view_help", { clear = true })
	api.nvim_create_autocmd("WinLeave", {
		group = group,
		buffer = buf,
		callback = function()
			vim.schedule(function()
				if state and state.buf == buf then
					state.origin = nil -- focus already went somewhere else
					M.close()
				end
			end)
		end,
	})
	state = { win = win, buf = buf, heads = r.heads, origin = origin }
end

function M.toggle(ctx)
	if M.is_open() then
		return M.close()
	end
	M.open(ctx)
end

M._state = function()
	return state
end
M._ns = ns

return M

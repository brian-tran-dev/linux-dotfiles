-- The one diff-view session (specs/sessions.md): start / replace / hide / restore /
-- end, file selection, content loading, view switching, session-local commands/keys.
local api = vim.api
local uv = vim.uv
local config = require("diff_view.config")
local util = require("diff_view.util")
local git = require("diff_view.git")
local keys = require("diff_view.keys")
local marks = require("diff_view.marks")

local M = {}

-- Persisted while hidden (small): see sessions.md "Kept while hidden".
---@type table|nil
local state = nil
-- Runtime, only while shown.
---@type table|nil
local rt = nil

local KIND_TITLE = { commit = "Files", conflict = "Conflicts", log = "History" }

-- Async replies are matched to their request by token. One counter for every
-- session: a reply for an ended session can never carry a token the next session
-- also handed out (per-session counters both started at 1).
local seq = 0
local function next_token()
	seq = seq + 1
	return seq
end

local function opts()
	return config.options
end

----------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------

local function current_file_dir()
	local buf = api.nvim_get_current_buf()
	local name = api.nvim_buf_get_name(buf)
	if vim.bo[buf].buftype == "" and name ~= "" and not name:match("^%w+://") then
		return vim.fs.dirname(name), name
	end
	return uv.cwd(), nil
end

local function is_session_win(win)
	return rt ~= nil and rt.layout ~= nil and rt.layout:owns(win or api.nvim_get_current_win())
end

local function in_session()
	return is_session_win(api.nvim_get_current_win())
end

local function has_nul(s)
	return s ~= nil and s:sub(1, 8000):find("\0", 1, true) ~= nil
end

local function comparison_label()
	local c = state.comparison
	if state.kind == "conflict" then
		return "conflicts"
	elseif state.kind == "log" then
		return "history"
	elseif c.mode == "now" then
		return "HEAD~1 → HEAD"
	elseif c.mode == "single" then
		return ("%s~1 → %s"):format(c.label, c.label)
	elseif c.mode == "cmp" then
		return c.a .. " → " .. c.b
	end
	return "HEAD → working tree"
end

----------------------------------------------------------------------------------------
-- Content cache (memory only, LRU by bytes, keyed by immutable blob ids / specs)
----------------------------------------------------------------------------------------

local cache = { map = {}, order = {}, bytes = 0 }

local function cache_get(key)
	local v = cache.map[key]
	if v then
		for i, k in ipairs(cache.order) do
			if k == key then
				table.remove(cache.order, i)
				break
			end
		end
		cache.order[#cache.order + 1] = key
	end
	return v
end

local function cache_put(key, value)
	if cache.map[key] then
		return
	end
	local cap = opts().cache_mb * 1024 * 1024
	if #value > cap / 4 then
		return
	end
	cache.map[key] = value
	cache.order[#cache.order + 1] = key
	cache.bytes = cache.bytes + #value
	while cache.bytes > cap and #cache.order > 1 do
		local old = table.remove(cache.order, 1)
		cache.bytes = cache.bytes - #(cache.map[old] or "")
		cache.map[old] = nil
	end
end

local function cache_clear()
	cache = { map = {}, order = {}, bytes = 0 }
end

--- Contents for a cat-file spec; cached when `id` (blob id) is known.
local function load_blob(spec, id, cb)
	if not spec then
		return cb(nil)
	end
	local key = id or nil
	if key then
		local hit = cache_get(key)
		if hit then
			return cb(hit)
		end
	end
	rt.catfile:get(spec, function(content)
		if content and key then
			cache_put(key, content)
		end
		cb(content)
	end)
end

----------------------------------------------------------------------------------------
-- Keys shared by every session buffer
----------------------------------------------------------------------------------------

local function focus_panel(n)
	if not rt then
		return
	end
	if n == 1 and not rt.layout:side_open() then
		M.toggle_side(true)
		return
	end
	local panels = rt.layout:panels()
	local w = panels[n]
	if w and api.nvim_win_is_valid(w) then
		api.nvim_set_current_win(w)
	end
end

local function map_common(buf, real)
	local check = real and in_session or nil
	keys.map(buf, { "n", "v", "i" }, "<C-s>", function()
		if api.nvim_get_mode().mode:sub(1, 1) == "i" then
			vim.cmd("stopinsert")
		end
		M.toggle_side()
	end, { desc = "diff-view: toggle side menu", check = check })
	for n = 1, 9 do
		keys.map(buf, "n", "<leader>" .. n, function()
			focus_panel(n)
		end, { desc = "diff-view: panel " .. n, check = check })
	end
	if state and state.kind == "commit" then
		keys.map(buf, "n", "<leader>ff", function()
			M.find_file()
		end, { desc = "Find changed file", check = check })
		keys.map(buf, "n", "<leader>fg", function()
			M.grep()
		end, { desc = "Grep the changed files (old and new text)", check = check })
	end
	keys.map(buf, "n", "<leader>/", function()
		M.help()
	end, { desc = "diff-view: keys and commands", check = check })
	-- right-click in the file tree, from any session window (a click uses the keys of
	-- the window it was made from); anywhere else it keeps its normal behaviour. Quick
	-- clicks on the same row arrive as double / triple clicks: each one toggles too.
	if rt and rt.tv then
		for _, lhs in ipairs({ "<RightMouse>", "<2-RightMouse>", "<3-RightMouse>", "<4-RightMouse>" }) do
			keys.map(buf, { "n", "i" }, lhs, function()
				if api.nvim_get_mode().mode:sub(1, 1) == "i" then
					vim.cmd("stopinsert")
				end
				local pos = vim.fn.getmousepos()
				if rt and rt.tv then
					-- winrow counts the winbar; the blank rows above the first row give line 0
					local bar = vim.fn.getwininfo(pos.winid)[1].winbar or 0
					rt.tv:click(pos.line, pos.wincol, pos.winrow - bar)
				end
			end, {
				desc = "diff-view: right-click a folder to expand / collapse it, a file to open it",
				check = function()
					local tv = rt and rt.tv
					local pos = vim.fn.getmousepos()
					return tv ~= nil and tv.win ~= nil and pos.winid == tv.win and pos.winrow > (vim.fn.getwininfo(tv.win)[1].winbar or 0)
				end,
			})
		end
	end
end

local function is_real(buf)
	return vim.bo[buf].buftype == "" and api.nvim_buf_get_name(buf) ~= ""
end

-- git-lens draws blame lines as virtual lines; pause it for real buffers shown in
-- session panes so they don't mix with deleted lines or break side-by-side alignment.
local function lens_pause(buf)
	if not (rt and buf and api.nvim_buf_is_valid(buf)) then
		return
	end
	local ok, lens = pcall(require, "git_lens")
	if ok and lens.pause then
		lens.pause(buf)
		rt.lens_paused = rt.lens_paused or {}
		rt.lens_paused[buf] = true
	end
end

local function lens_resume_all()
	if not (rt and rt.lens_paused) then
		return
	end
	local ok, lens = pcall(require, "git_lens")
	for buf in pairs(rt.lens_paused) do
		if ok and lens.resume then
			pcall(lens.resume, buf)
		end
	end
	rt.lens_paused = nil
end

local function map_view_keys(view, view_kind)
	for _, buf in ipairs(view:buffers()) do
		local real = is_real(buf)
		local check = real and in_session or nil
		map_common(buf, real)
		local none = view_kind == "conflict" and "No more conflicts" or "No more changes"
		keys.map(buf, "n", "<leader>j", function()
			if not view:next_change() then
				util.notify(none)
			end
		end, { desc = view_kind == "conflict" and "Next conflict" or "Next change", check = check })
		keys.map(buf, "n", "<leader>k", function()
			if not view:prev_change() then
				util.notify(none)
			end
		end, { desc = view_kind == "conflict" and "Previous conflict" or "Previous change", check = check })
		if view_kind == "conflict" then
			for lhs, which in pairs({ ["<leader>ao"] = "ours", ["<leader>at"] = "theirs", ["<leader>ab"] = "both" }) do
				keys.map(buf, "n", lhs, function()
					if not view:accept(which) then
						util.notify("No conflict under cursor")
					end
					M.update_resolved()
				end, { desc = "Accept " .. which, check = check })
			end
			pcall(function()
				require("which-key").add({ { "<leader>a", group = "accept", buffer = buf } })
			end)
		end
		if view.key_down and real then
			for _, lhs in ipairs({ "j", "<Down>" }) do
				keys.map(buf, "n", lhs, function()
					local count = vim.v.count1
					if not view:key_down(count) then
						api.nvim_feedkeys(tostring(count) .. api.nvim_replace_termcodes(lhs, true, true, true), "n", false)
					end
				end, { desc = "diff-view: down (enters deleted lines)", check = check })
			end
			for _, lhs in ipairs({ "k", "<Up>" }) do
				keys.map(buf, "n", lhs, function()
					local count = vim.v.count1
					if not view:key_up(count) then
						api.nvim_feedkeys(tostring(count) .. api.nvim_replace_termcodes(lhs, true, true, true), "n", false)
					end
				end, { desc = "diff-view: up (enters deleted lines)", check = check })
			end
		end
	end
end

----------------------------------------------------------------------------------------
-- Main area: closing and showing panes/views
----------------------------------------------------------------------------------------

-- The main-area pane that holds the cursor line: the result pane of the three-pane
-- conflict view, else the last (new side) pane.
local function primary_pane()
	local panes = rt.layout:panes()
	if rt.view_kind == "conflict" and #panes >= 3 then
		return panes[2]
	end
	return panes[#panes]
end

local function focus_main()
	if not rt then
		return
	end
	local target = primary_pane()
	if target and api.nvim_win_is_valid(target) then
		api.nvim_set_current_win(target)
	end
end

-- An open that asked for focus (the file picker) has finished: focus its pane.
local function maybe_focus()
	if rt.focus_token and rt.focus_token == rt.token then
		rt.focus_token = nil
		focus_main()
	end
end

local function close_view()
	if not rt then
		return
	end
	-- Swap every main-area window to the placeholder first: wiping a buffer that is
	-- still shown would close its window (and the tab with its last window).
	if rt.layout and rt.layout:valid() and rt.layout.placeholder and api.nvim_buf_is_valid(rt.layout.placeholder) then
		for _, w in ipairs(rt.layout:main_windows()) do
			util.set_win_buf(w, rt.layout.placeholder)
		end
	end
	lens_resume_all()
	if rt.view then
		local bufs = rt.view:buffers()
		pcall(rt.view.close, rt.view)
		for _, b in ipairs(bufs) do
			if api.nvim_buf_is_valid(b) then
				keys.unmap_buf(b)
			end
		end
		rt.view = nil
	end
	if rt.pane_buf then
		keys.unmap_buf(rt.pane_buf)
		if api.nvim_buf_is_valid(rt.pane_buf) then
			-- shown nowhere after set_main(); wipe it
			pcall(api.nvim_buf_delete, rt.pane_buf, { force = true })
		end
		rt.pane_buf = nil
	end
	rt.view_kind = nil
end

--- Show a read-only buffer (message or summary) in a single main pane.
local function show_pane(buf, title)
	close_view()
	local wins = rt.layout:set_main("single")
	util.set_win_buf(wins[1], buf)
	rt.layout:pane_options(wins[1], "single")
	vim.wo[wins[1]].winfixbuf = false
	rt.layout:set_titles({ { wins[1], 2, title } })
	rt.pane_buf = buf
	rt.view_kind = "pane"
	map_common(buf, false)
	for _, k in ipairs({ "<leader>j", "<leader>k" }) do
		keys.map(buf, "n", k, function()
			util.notify("No more changes")
		end, { desc = "diff-view: no changes here" })
	end
	maybe_focus()
end

local function message(lines, title)
	show_pane(require("diff_view.panes").message(lines), title or lines[1])
end

local function set_winbars(entry)
	local panes = rt.layout:panes()
	local path = entry and entry.path or ""
	if rt.view_kind == "conflict" then
		if #panes >= 3 then
			rt.layout:set_titles({
				{ panes[1], 2, "ours · " .. path },
				{ panes[2], 3, "result · " .. path },
				{ panes[3], 4, "theirs · " .. path },
			})
		elseif panes[1] then
			rt.layout:set_titles({ { panes[1], 2, path } })
		end
		return
	end
	if #panes >= 2 then
		local function short(rev)
			return #rev > 12 and rev:match("^%x+$") and rev:sub(1, 7) or rev
		end
		local oldrev = entry.old_ref and entry.old_ref:match("^(.-):")
		local newrev = entry.new_ref and entry.new_ref:match("^(.-):")
		local old_title = oldrev and ("old · %s · %s"):format(short(oldrev), entry.old_path or entry.path)
			or "old · (new file)"
		local new_title
		if entry.deleted then
			new_title = "new · (deleted)"
		else
			new_title = ("new · %s · %s"):format(newrev and short(newrev) or "working tree", path)
		end
		rt.layout:set_titles({ { panes[1], 2, old_title }, { panes[2], 3, new_title } })
	elseif panes[1] then
		local title = path
		if entry.old_path then
			title = entry.old_path .. " → " .. path
		end
		rt.layout:set_titles({ { panes[1], 2, title .. "  ·  " .. comparison_label() } })
	end
end

local function apply_pane_options()
	for _, w in ipairs(rt.layout:panes()) do
		rt.layout:pane_options(w)
	end
end

--- Update counts of the current file from a fresh diff (editable buffers).
local refresh_counts
refresh_counts = util.debounce(150, function()
	if rt and rt.tv then
		rt.tree:recount()
		rt.tv:render(rt.tv:current())
	end
end)

----------------------------------------------------------------------------------------
-- Opening a file entry
----------------------------------------------------------------------------------------

----------------------------------------------------------------------------------------
-- Where the diff was when the session was hidden (sessions.md "Kept while hidden")
----------------------------------------------------------------------------------------

-- Text of the shown file's new side, for following the cursor line when the file
-- changes while hidden. Commit history (log) is immutable: nothing to keep.
local function new_side_text(entry)
	if not entry or entry.deleted or state.kind == "log" then
		return nil
	end
	local lines
	if entry.worktree or state.kind == "conflict" then
		local buf = vim.fn.bufnr(rt.root .. "/" .. entry.path)
		if buf > 0 and api.nvim_buf_is_loaded(buf) then
			lines = api.nvim_buf_get_lines(buf, 0, -1, false)
		end
	elseif entry.new_sha then
		local text = cache_get(entry.new_sha)
		lines = text and util.split_lines(text)
	end
	return lines and table.concat(lines, "\n") or nil
end

-- The diff's cursor line, its screen row, the focused pane (nil: focus was not in the
-- main area) and the file's text. Read through the session tab's windows, so it also
-- works from another tab.
local function capture_pos()
	if not (rt and rt.view and rt.entry and rt.layout:valid()) then
		return nil
	end
	local ok, line = pcall(rt.view.cursor_line, rt.view)
	if not ok or not line then
		return nil
	end
	local cur = api.nvim_tabpage_get_win(rt.layout.tab)
	local panes = rt.layout:panes()
	local pane
	for i, w in ipairs(panes) do
		if w == cur then
			pane = i
		end
	end
	local w = pane and cur or primary_pane()
	return {
		restore = true,
		path = rt.entry.path,
		hash = state.kind == "log" and state.log_cursor or nil,
		line = line,
		text = new_side_text(rt.entry),
		winline = w and api.nvim_win_is_valid(w) and api.nvim_win_call(w, vim.fn.winline) or nil,
		pane = pane,
	}
end

-- Scroll `w` so its cursor sits on screen row `winline` (as far as the window allows),
-- without moving the cursor.
local function keep_row(w, winline)
	if not winline then
		return
	end
	api.nvim_win_call(w, function()
		local row = api.nvim_win_get_cursor(w)[1]
		winline = math.min(winline, api.nvim_win_get_height(w))
		for _ = 1, 3 do
			local d = vim.fn.winline() - winline
			if d == 0 then
				break
			end
			local v = vim.fn.winsaveview()
			vim.cmd(("normal! %d%s"):format(math.abs(d), d > 0 and "\5" or "\25"))
			-- no progress, or the scroll would move the cursor off its line: stop
			if api.nvim_win_get_cursor(w)[1] ~= row then
				vim.fn.winrestview(v)
				break
			end
			if vim.deep_equal(v, vim.fn.winsaveview()) then
				break
			end
		end
	end)
end

-- Put a restored view back: the cursor line, followed through the changes when the
-- file's text differs from the kept one (`now`: its lines as shown now), the same
-- screen row, focus on the pane that had it.
local function restore_pos(view, pos, now)
	local line = pos.line
	if pos.text and now and table.concat(now, "\n") ~= pos.text then
		local before = pos.text == "" and {} or vim.split(pos.text, "\n", { plain = true })
		line = require("diff_view.engine").follow_line(before, now, line)
	end
	pcall(view.set_cursor_line, view, line)
	local panes = rt.layout:panes()
	local w = pos.pane and panes[pos.pane] or primary_pane()
	if not (w and api.nvim_win_is_valid(w)) then
		return
	end
	if pos.pane then
		api.nvim_set_current_win(w)
	end
	keep_row(w, pos.winline)
end

-- Where to land outside the session when it is hidden from inside: the diff's file as
-- it is in the working tree (the log's file in :diffLog), at the diff's cursor line
-- and column. `from`: the lines that line counts in when the diff shows another version
-- than the file (a commit's), to follow it into the file; nil when the diff shows the
-- file's own buffer.
local function outside_target()
	if not (rt and rt.view and rt.entry and rt.layout:valid()) then
		return nil
	end
	local ok, line = pcall(rt.view.cursor_line, rt.view)
	if not ok or not line then
		return nil
	end
	local rel = state.kind == "log" and state.log_path or rt.entry.path
	local abs = rt.root .. "/" .. rel
	local st = uv.fs_stat(abs)
	if not st or st.type ~= "file" then
		return nil -- deleted, or a submodule
	end
	local from
	if rt.view_kind == "diff" and not rt.shown_real then
		-- without a new side (a deleted file) the line is on the old side
		from = rt.shown_new or rt.shown_old
	end
	local cur = api.nvim_tabpage_get_win(rt.layout.tab)
	local w = vim.tbl_contains(rt.layout:panes(), cur) and cur or primary_pane()
	local col, winline = 0, nil
	if w and api.nvim_win_is_valid(w) then
		col = api.nvim_win_get_cursor(w)[2]
		winline = api.nvim_win_call(w, vim.fn.winline)
	end
	return { abs = abs, line = line, col = col, winline = winline, from = from }
end

-- A window of the current tab to show a file in: one already showing it, else the
-- current window, else the first plain file window. Never a float or a 'winfixbuf'
-- window.
local function landing_window(buf)
	local function usable(w)
		return api.nvim_win_get_config(w).relative == "" and not vim.wo[w].winfixbuf
	end
	local wins = api.nvim_tabpage_list_wins(0)
	for _, w in ipairs(wins) do
		if buf > 0 and api.nvim_win_get_buf(w) == buf and usable(w) then
			return w
		end
	end
	local cur = api.nvim_get_current_win()
	if usable(cur) then
		return cur
	end
	for _, w in ipairs(wins) do
		if usable(w) and vim.bo[api.nvim_win_get_buf(w)].buftype == "" then
			return w
		end
	end
	return nil
end

-- Open the target's file (as :edit would: jump list, alternate file, autocmds) and put
-- the cursor on its line, followed into the file's current text when needed.
local function land(t)
	local win = landing_window(vim.fn.bufnr(t.abs))
	if not win then
		return
	end
	api.nvim_set_current_win(win)
	if vim.fn.bufnr(t.abs) ~= api.nvim_win_get_buf(win) then
		if not pcall(vim.cmd.edit, vim.fn.fnameescape(t.abs)) then
			return
		end
	else
		vim.cmd("normal! m'")
	end
	local buf = api.nvim_win_get_buf(win)
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	local line = t.line
	if t.from and #t.from > 0 and table.concat(t.from, "\n") ~= table.concat(lines, "\n") then
		line = require("diff_view.engine").follow_line(t.from, lines, line)
	end
	line = math.max(1, math.min(line, #lines))
	local col = math.max(0, math.min(t.col or 0, #(lines[line] or "") - 1))
	api.nvim_win_set_cursor(win, { line, col })
	api.nvim_win_call(win, function()
		vim.cmd("normal! zz")
	end)
	keep_row(win, t.winline)
end

local function open_diff_view(entry, old, new, cursor)
	close_view()
	local mode = state.view_mode
	local view
	local function on_diff(result)
		if entry.worktree and result and rt then
			if entry.added ~= result.added or entry.removed ~= result.removed then
				entry.added, entry.removed = result.added, result.removed
				refresh_counts()
			end
		end
	end
	if new and new.buf then
		lens_pause(new.buf)
	end
	if mode == "multiple" then
		local wins = rt.layout:set_main("multi")
		view = require("diff_view.multi").open({
			left_win = wins[1],
			gutter_win = wins[2],
			right_win = wins[3],
			old = old,
			new = new,
			opts = opts(),
			on_diff = on_diff,
		})
	else
		local wins = rt.layout:set_main("single")
		view = require("diff_view.single").open({
			win = wins[1],
			old = old,
			new = new,
			opts = opts(),
			on_diff = on_diff,
		})
	end
	rt.view = view
	rt.view_kind = "diff"
	-- what the cursor line counts in (outside_target); the views hold these already
	rt.shown_real = new ~= nil and new.buf ~= nil
	rt.shown_new = new and new.lines
	rt.shown_old = old and old.lines
	apply_pane_options()
	set_winbars(entry)
	map_view_keys(view, "diff")
	if type(cursor) == "table" and cursor.restore then
		local now = new and (new.buf and api.nvim_buf_get_lines(new.buf, 0, -1, false) or new.lines)
		restore_pos(view, cursor, now)
		return
	elseif type(cursor) == "table" then
		-- a search match: focus first, an old line of an editable file opens the
		-- deleted-lines overlay, which needs its pane to be the current window
		maybe_focus()
		pcall(view.goto_match, view, cursor)
		return
	elseif cursor then
		pcall(view.set_cursor_line, view, cursor)
	else
		local panes = rt.layout:panes()
		local w = panes[#panes]
		if w and api.nvim_win_is_valid(w) then
			pcall(api.nvim_win_set_cursor, w, { 1, 0 })
			pcall(view.next_change, view)
			local cl = api.nvim_win_get_cursor(w)[1]
			if cl == 1 then
				-- change at line 1 or none: stay at the top
				pcall(api.nvim_win_set_cursor, w, { 1, 0 })
			end
		end
	end
	maybe_focus()
end

local function load_real_buffer(abs)
	local buf = vim.fn.bufadd(abs)
	if not api.nvim_buf_is_loaded(buf) then
		pcall(vim.fn.bufload, buf)
	end
	vim.bo[buf].buflisted = true
	return buf
end

--- Open the diff for one file entry (commit/log kinds).
---@param entry DVFile
---@param cursor? integer cursor line to restore
function M.open_entry(entry, cursor)
	if not rt then
		return
	end
	rt.token = next_token()
	local tok = rt.token
	rt.entry = entry
	local max = opts().max_file_mb * 1024 * 1024
	local title = entry.path
	if entry.submodule then
		local old = entry.old_sha and entry.old_sha:sub(1, 12) or "none"
		local new = entry.new_sha and entry.new_sha:sub(1, 12) or (entry.worktree and "working tree" or "none")
		return message({ "Submodule " .. entry.path, "old commit: " .. old, "new commit: " .. new }, title)
	end
	local function done(old_text, new_text, new_buf, new_size)
		if not rt or tok ~= rt.token then
			return
		end
		if (old_text and #old_text > max) or (new_size and new_size > max) then
			return message({
				"File too large to diff",
				"old: " .. require("diff_view.panes").human_size(old_text and #old_text or 0),
				"new: " .. require("diff_view.panes").human_size(new_size or (new_text and #new_text) or 0),
			}, title)
		end
		if entry.binary or has_nul(old_text) or has_nul(new_text) then
			return message({
				"Binary file",
				"old: " .. (old_text and require("diff_view.panes").human_size(#old_text) or "none"),
				"new: " .. require("diff_view.panes").human_size(new_size or (new_text and #new_text) or 0),
			}, title)
		end
		local old_lines = old_text and util.split_lines(old_text) or nil
		local new_lines = new_text and util.split_lines(new_text) or nil
		local ft = (new_buf and vim.bo[new_buf].filetype ~= "" and vim.bo[new_buf].filetype)
			or util.filetype(entry.path, new_lines or old_lines)
			or ""
		local old = { lines = old_lines, ft = ft, label = (entry.old_path or entry.path) }
		local new
		if new_buf then
			new = { buf = new_buf }
		elseif new_lines then
			new = { lines = new_lines, ft = ft, label = entry.path }
		else
			new = nil
		end
		if not old_lines and not new then
			return message({ "Empty file", entry.path }, title)
		end
		open_diff_view(entry, old, new, cursor)
	end

	load_blob(entry.old_ref, entry.old_sha, function(old_text)
		if not rt or tok ~= rt.token then
			return
		end
		if entry.worktree then
			if entry.deleted then
				return done(old_text, nil, nil, nil)
			end
			local abs = rt.root .. "/" .. entry.path
			local st = uv.fs_stat(abs)
			if not st then
				return done(old_text, nil, nil, nil)
			end
			if st.type == "directory" then
				return message({ "Submodule or directory: " .. entry.path }, title)
			end
			if st.size > max then
				return done(old_text, nil, nil, st.size)
			end
			-- binary check on the first bytes, then use the real buffer
			local fh = io.open(abs, "rb")
			local head = fh and fh:read(8000) or ""
			if fh then
				fh:close()
			end
			if has_nul(head) then
				return done(old_text, head, nil, st.size)
			end
			local buf = load_real_buffer(abs)
			return done(old_text, nil, buf, st.size)
		end
		load_blob(entry.new_ref, entry.new_sha, function(new_text)
			done(old_text, new_text, nil, nil)
		end)
	end)
end

--- Refresh the ✓ of the shown conflict file from its buffer (after accepts/edits).
function M.update_resolved()
	if not (rt and rt.view and rt.view_kind == "conflict" and rt.entry and rt.tv) then
		return
	end
	local ok, n = pcall(rt.view.unresolved, rt.view)
	if not ok then
		return
	end
	local resolved = n == 0
	if rt.entry.resolved ~= resolved then
		rt.entry.resolved = resolved
		rt.tv:render(rt.tv:current())
	end
end

local update_resolved_later = util.debounce(150, function()
	M.update_resolved()
end)

--- Open a conflicted file.
function M.open_conflict(entry, cursor)
	if not rt then
		return
	end
	rt.token = next_token()
	rt.entry = entry
	local conflict = require("diff_view.conflict")
	local st = entry.status
	if st ~= "UU" and st ~= "AA" then
		return message(conflict.describe(entry), entry.path)
	end
	local abs = rt.root .. "/" .. entry.path
	local fst = uv.fs_stat(abs)
	if not fst or fst.type ~= "file" then
		return message(conflict.describe(entry), entry.path)
	end
	local fh = io.open(abs, "rb")
	local head = fh and fh:read(8000) or ""
	if fh then
		fh:close()
	end
	if has_nul(head) then
		return message({ "Binary file in conflict", entry.path, "Resolve it outside diff-view." }, entry.path)
	end
	local buf = load_real_buffer(abs)
	close_view()
	lens_pause(buf)
	local view
	if state.view_mode == "multiple" then
		local w = rt.layout:set_main("conflict3")
		view = conflict.open_multi({
			ours_win = w[1],
			gutter1_win = w[2],
			result_win = w[3],
			gutter2_win = w[4],
			theirs_win = w[5],
			buf = buf,
			opts = opts(),
		})
	else
		local w = rt.layout:set_main("single")
		view = conflict.open_single({ win = w[1], buf = buf, opts = opts() })
	end
	rt.view = view
	rt.view_kind = "conflict"
	if rt.conflict_au then
		pcall(api.nvim_del_autocmd, rt.conflict_au)
	end
	rt.conflict_au = api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
		group = rt.group,
		buffer = buf,
		callback = function()
			update_resolved_later()
		end,
	})
	apply_pane_options()
	set_winbars(entry)
	map_view_keys(view, "conflict")
	if type(cursor) == "table" and cursor.restore then
		restore_pos(view, cursor, api.nvim_buf_get_lines(buf, 0, -1, false))
	elseif cursor then
		pcall(view.set_cursor_line, view, cursor)
	else
		local panes = rt.layout:panes()
		local w = state.view_mode == "multiple" and panes[2] or panes[1]
		if w then
			pcall(api.nvim_win_set_cursor, w, { 1, 0 })
			pcall(view.next_change, view)
		end
	end
end

----------------------------------------------------------------------------------------
-- Tree selection
----------------------------------------------------------------------------------------

local function select_node(idx, cursor)
	if not rt or not rt.tree then
		return
	end
	local n = rt.tree.nodes[idx]
	if not n then
		return
	end
	state.cursor_path = n.path
	state.cursor_kind = n.kind
	if rt.tv then
		rt.tv:set_previewed(idx)
	end
	if n.kind == "dir" then
		rt.token = next_token()
		rt.entry = nil
		local width = rt.layout:panes()[1] and api.nvim_win_get_width(rt.layout:panes()[1]) or 80
		local buf = require("diff_view.panes").summary(rt.tree, idx, rt.root, width)
		show_pane(buf, n.path .. "/")
		return
	end
	if state.kind == "conflict" then
		M.open_conflict(n.file, cursor)
	else
		M.open_entry(n.file, cursor)
	end
end

----------------------------------------------------------------------------------------
-- <leader>ff: pick one of the listed files (commit sessions)
----------------------------------------------------------------------------------------

--- Show tree node `idx` (a file) in the main area and focus its pane.
local function open_node(idx)
	if not (rt and rt.tree and rt.tv and idx) then
		return
	end
	rt.tv:goto_node(idx) -- opens its folders; moves the tree cursor when the menu is open
	rt.focus_token = seq + 1 -- the open below takes the next token
	select_node(idx)
	if rt and rt.focus_token and rt.token < rt.focus_token then
		rt.focus_token = nil
	end
end

--- Show a file of the tree in the main area and focus its pane.
local function open_path(path)
	if rt and rt.tree then
		open_node(rt.tree:find(path, "file"))
	end
end

local function picker_preview(f)
	local lines = { (f.status or "") .. "  " .. f.path }
	if f.old_path then
		lines[#lines + 1] = "← " .. f.old_path
	end
	if f.binary then
		lines[#lines + 1] = "binary"
	elseif f.added or f.removed then
		lines[#lines + 1] = ("+%d −%d"):format(f.added or 0, f.removed or 0)
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = f.deleted and "Deleted in this comparison." or "Not the working tree: pick it to see the diff."
	return table.concat(vim.tbl_map(util.sanitize, lines), "\n")
end

--- `<leader>ff` in a commit session: fuzzy-find among the files in the tree only.
--- Uses the snacks.nvim picker when it is installed, otherwise vim.ui.select.
function M.find_file()
	if not (rt and rt.tree and state.kind == "commit") then
		return
	end
	local files = {}
	for _, k in ipairs(rt.tree:file_nodes()) do
		files[#files + 1] = rt.tree.nodes[k].file
	end
	if #files == 0 then
		return util.notify("No changes")
	end
	local root = rt.root
	local function choose(path)
		vim.schedule(function()
			if rt and rt.root == root then
				open_path(path)
			end
		end)
	end
	local ok, snacks = pcall(require, "snacks")
	if ok and type(snacks) == "table" and snacks.picker and snacks.picker.pick then
		local status_hl = require("diff_view.tree_view").status_hl
		local items = {}
		for i, f in ipairs(files) do
			local worktree = f.worktree and not f.deleted and uv.fs_stat(root .. "/" .. f.path) ~= nil
			items[i] = {
				text = f.path,
				file = f.path,
				cwd = root,
				dv_path = f.path,
				dv_status = f.status or "",
				dv_kind = f.kind,
				preview = worktree and "file" or { text = picker_preview(f), loc = false },
			}
		end
		snacks.picker.pick({
			title = "Changed files",
			items = items,
			cwd = root,
			preview = "preview",
			format = function(item, picker)
				local ret = {}
				local st = item.dv_status
				for c = 1, 2 do
					local ch = st:sub(c, c)
					ch = ch == "" and " " or ch
					ret[#ret + 1] = { ch, status_hl(item.dv_kind, ch, c) or "Normal" }
				end
				ret[#ret + 1] = { " ", virtual = true }
				vim.list_extend(ret, snacks.picker.format.filename(item, picker))
				return ret
			end,
			confirm = function(picker, item)
				picker:close()
				if item then
					choose(item.dv_path)
				end
			end,
		})
		return
	end
	vim.ui.select(files, {
		prompt = "Changed files",
		format_item = function(f)
			return util.sanitize(("%-2s %s"):format(f.status or "", f.path))
		end,
	}, function(f)
		if f then
			choose(f.path)
		end
	end)
end

----------------------------------------------------------------------------------------
-- <leader>fg: search the text of the listed files, old and new (commit sessions)
----------------------------------------------------------------------------------------

--- Show search match `m` ({ path, side = "old"|"new", lnum, col }) and focus it.
local function open_match(m)
	if not (rt and rt.tree and rt.tv) then
		return
	end
	local idx = rt.tree:find(m.path, "file")
	if not idx then
		return
	end
	rt.tv:goto_node(idx)
	rt.focus_token = seq + 1 -- the open below takes the next token
	select_node(idx, { side = m.side, lnum = m.lnum, col = m.col })
	if rt and rt.focus_token and rt.token < rt.focus_token then
		rt.focus_token = nil
	end
end

--- Both sides of every file in `files`, lined up for searching, in the same order:
--- cb({ { path, old_path, ft, rows } }, skipped). Binary, submodule and oversized
--- files are skipped, and loading stops at `search_max_mb` in all. Unsaved edits of
--- working-tree files are searched (their buffer), as the main area shows them.
local function load_search_files(files, cb)
	local o = opts()
	local max = o.max_file_mb * 1024 * 1024
	local budget = o.search_max_mb * 1024 * 1024
	local engine = require("diff_view.engine")
	local search = require("diff_view.search")
	local root, catfile = rt.root, rt.catfile
	local loaded, used, skipped = {}, 0, 0
	local pending, finished = 1, false
	local function finish()
		pending = pending - 1
		if pending == 0 and not finished then
			finished = true
			local out = {}
			for i = 1, #files do
				out[#out + 1] = loaded[i]
			end
			cb(out, skipped)
		end
	end
	local function blob(spec, id, done)
		if not spec then
			return done(nil)
		end
		local hit = id and cache_get(id)
		if hit then
			return done(hit)
		end
		catfile:get(spec, done)
	end
	local function add(i, f, old_text, new_text, new_lines, new_size)
		new_size = new_size or (new_text and #new_text or 0)
		local old_size = old_text and #old_text or 0
		if has_nul(old_text) or has_nul(new_text) or old_size > max or new_size > max or used + old_size + new_size > budget then
			skipped = skipped + 1
			return
		end
		used = used + old_size + new_size
		local old_lines = old_text and util.split_lines(old_text) or {}
		new_lines = new_lines or (new_text and util.split_lines(new_text)) or {}
		local res = engine.diff_lines(old_lines, new_lines, { max_cost = o.max_cost, word_diff_max_lines = 0 })
		loaded[i] = {
			path = f.path,
			old_path = f.old_path,
			ft = util.filetype(f.path, #new_lines > 0 and new_lines or old_lines) or "",
			rows = search.rows(old_lines, new_lines, res.hunks or {}),
		}
	end
	for i, f in ipairs(files) do
		if f.binary or f.submodule then
			skipped = skipped + 1
		else
			pending = pending + 1
			blob(f.old_ref, f.old_sha, function(old_text)
				local ok = pcall(function()
					if not rt or rt.root ~= root then
						return
					end
					if not f.worktree then
						pending = pending + 1
						blob(f.new_ref, f.new_sha, function(new_text)
							if rt and rt.root == root then
								pcall(add, i, f, old_text, new_text)
							end
							finish()
						end)
						return
					end
					local abs = root .. "/" .. f.path
					local buf = vim.fn.bufnr(abs)
					if f.deleted then
						add(i, f, old_text, nil)
					elseif buf > 0 and api.nvim_buf_is_loaded(buf) then
						local n = api.nvim_buf_line_count(buf)
						add(i, f, old_text, nil, api.nvim_buf_get_lines(buf, 0, -1, false), api.nvim_buf_get_offset(buf, n))
					else
						local st = uv.fs_stat(abs)
						if not st or st.type ~= "file" then
							add(i, f, old_text, nil)
						elseif st.size > max then
							skipped = skipped + 1
						else
							local fh = io.open(abs, "rb")
							local text = fh and fh:read("*a") or ""
							if fh then
								fh:close()
							end
							add(i, f, old_text, text)
						end
					end
				end)
				if not ok then
					skipped = skipped + 1
				end
				finish()
			end)
		end
	end
	finish()
end

local MARK = { [0] = { " ", "Normal" }, [1] = { "−", "DiffViewCountDelete" }, [2] = { "+", "DiffViewCountAdd" } }

--- Picker items for the search matches.
local function search_items(files, matches, root)
	local items = {}
	for i, m in ipairs(matches) do
		local f = files[m.fi]
		local path = m.side == 1 and f.old_path or f.path
		local line = f.rows.lines[m.row]
		items[i] = {
			text = path .. ":" .. line,
			file = path,
			cwd = root,
			pos = { m.lnum, m.col },
			line = line,
			positions = m.positions,
			dv_fi = m.fi,
			dv_row = m.row,
			dv_side = m.side,
			dv_match = { path = f.path, side = m.side == 1 and "old" or "new", lnum = m.lnum, col = m.col },
		}
	end
	return items
end

--- `<leader>fg` in a commit session: live search through the text of the files in
--- the tree, old and new, so a match can be an added, a deleted or an unchanged line.
--- Uses the snacks.nvim picker when it is installed, otherwise vim.ui.input + select.
function M.grep()
	if not (rt and rt.tree and state.kind == "commit") then
		return
	end
	local files = {}
	for _, k in ipairs(rt.tree:file_nodes()) do
		files[#files + 1] = rt.tree.nodes[k].file
	end
	if #files == 0 then
		return util.notify("No changes")
	end
	local root = rt.root
	local search = require("diff_view.search")
	local max_results = opts().search_max_results
	local slow = vim.defer_fn(function()
		util.notify(("Reading %d files to search…"):format(#files))
	end, 400)
	load_search_files(files, function(sfiles, skipped)
		pcall(function()
			slow:stop()
			slow:close()
		end)
		if not rt or rt.root ~= root then
			return
		end
		local function choose(m)
			vim.schedule(function()
				if rt and rt.root == root then
					open_match(m)
				end
			end)
		end
		local title = ("Grep %d changed file%s"):format(#sfiles, #sfiles == 1 and "" or "s")
			.. (skipped > 0 and (" (%d skipped)"):format(skipped) or "")
		local ok, snacks = pcall(require, "snacks")
		if ok and type(snacks) == "table" and snacks.picker and snacks.picker.pick then
			local hl = snacks.picker.highlight
			snacks.picker.pick({
				title = title,
				live = true,
				supports_live = true,
				regex = true,
				show_empty = true,
				cwd = root,
				finder = function(o, ctx)
					local q = ctx.filter.search
					if q == "" then
						return {}
					end
					local matches = search.find(sfiles, search.pattern(q, o.regex ~= false), max_results)
					return matches and search_items(sfiles, matches, root) or {}
				end,
				format = function(item, picker)
					local mark = MARK[item.dv_side]
					local ret = { { mark[1], mark[2] }, { " ", virtual = true } }
					vim.list_extend(ret, snacks.picker.format.filename(item, picker))
					if item.positions then
						hl.matches(ret, item.positions, hl.offset(ret))
					end
					hl.format(item, item.line, ret)
					return ret
				end,
				-- the file as the single view shows it: deleted and added lines in place
				preview = function(ctx)
					local item = ctx.item
					local f = sfiles[item.dv_fi]
					ctx.preview:reset()
					ctx.preview:set_lines(f.rows.lines)
					ctx.preview:highlight({ ft = f.ft ~= "" and f.ft or nil, file = f.path })
					-- row numbers would not be line numbers here: a −/+ sign instead
					ctx.preview:wo({ number = false, relativenumber = false, signcolumn = "yes:1", cursorline = true })
					local ns = ctx.preview:ns()
					for r, s in ipairs(f.rows.side) do
						if s ~= 0 then
							pcall(api.nvim_buf_set_extmark, ctx.buf, ns, r - 1, 0, {
								line_hl_group = s == 1 and "DiffViewDelete" or "DiffViewAdd",
								sign_text = MARK[s][1],
								sign_hl_group = MARK[s][2],
								priority = 50,
							})
						end
					end
					for _, p in ipairs(item.positions or {}) do
						pcall(api.nvim_buf_set_extmark, ctx.buf, ns, item.dv_row - 1, p - 1, {
							end_col = p,
							hl_group = "SnacksPickerSearch",
							priority = 200,
						})
					end
					pcall(api.nvim_win_set_cursor, ctx.win, { item.dv_row, item.pos[2] })
					api.nvim_win_call(ctx.win, function()
						vim.cmd("normal! zz")
					end)
					local where = item.dv_side == 1 and "deleted, old line " or (item.dv_side == 2 and "added, line " or "line ")
					ctx.preview:set_title(util.sanitize(item.file) .. "  ·  " .. where .. item.pos[1])
				end,
				confirm = function(picker, item)
					picker:close()
					if item then
						choose(item.dv_match)
					end
				end,
			})
			return
		end
		vim.ui.input({ prompt = title .. ": " }, function(q)
			if not q or q == "" then
				return
			end
			local matches, err = search.find(sfiles, search.pattern(q, true), max_results)
			if not matches then
				return util.notify("Invalid pattern: " .. util.sanitize(err or q), vim.log.levels.WARN)
			end
			if #matches == 0 then
				return util.notify("No matches")
			end
			vim.ui.select(search_items(sfiles, matches, root), {
				prompt = "Matches",
				format_item = function(it)
					return util.sanitize(("%s %s:%d: %s"):format(MARK[it.dv_side][1], it.file, it.pos[1], it.line))
				end,
			}, function(it)
				if it then
					choose(it.dv_match)
				end
			end)
		end)
	end)
end

----------------------------------------------------------------------------------------
-- Listing
----------------------------------------------------------------------------------------

local function mark_resolved(files)
	local conflict = require("diff_view.conflict")
	for _, f in ipairs(files) do
		if f.status == "UU" or f.status == "AA" then
			local abs = rt.root .. "/" .. f.path
			local buf = vim.fn.bufnr(abs)
			local lines
			if buf > 0 and api.nvim_buf_is_loaded(buf) then
				lines = api.nvim_buf_get_lines(buf, 0, -1, false)
			else
				local fh = io.open(abs, "rb")
				if fh then
					lines = util.split_lines(fh:read("*a") or "")
					fh:close()
				end
			end
			f.resolved = lines ~= nil and not conflict.has_markers(lines)
		end
	end
end

--- Fetch the file list for the current comparison.
local function list_files(cb)
	local root = rt.root
	if state.kind == "conflict" then
		return require("diff_view.status").conflicts(root, cb)
	end
	local status = require("diff_view.status")
	local c = state.comparison
	if c.mode == "now" then
		return status.now_revs(root, function(a, b)
			if not a then
				return cb({}, nil)
			end
			c.a_rev, c.b_rev = a, b
			status.commits(root, a, b, cb)
		end)
	elseif c.mode == "single" then
		return status.commits(root, c.a_rev, c.b_rev, cb)
	elseif c.mode == "cmp" then
		return status.commits(root, c.a, c.b, cb)
	end
	return status.working(root, cb)
end

--- The side menu's title: "Files (N)" / "Conflicts (N)", N the files in the tree,
--- once the list is in; "History" for the log.
local function side_title()
	local title = KIND_TITLE[state.kind]
	if state.kind ~= "log" and rt and rt.files then
		return ("%s (%d)"):format(title, #rt.files)
	end
	return title
end

local function update_side_title()
	if rt and rt.layout:side_open() then
		rt.layout:winbar(rt.layout.side_win, 1, side_title())
	end
end

local function apply_files(files, initial)
	if not rt then
		return
	end
	if state.kind == "conflict" then
		mark_resolved(files)
	end
	rt.files = files
	update_side_title()
	marks.prune(rt.root, files)
	local tree = require("diff_view.tree").build(files, {
		flatten_dirs = opts().flatten_dirs,
		expanded = state.expanded,
	})
	local prev_path = state.cursor_path
	local prev_kind = state.cursor_kind
	local prev_entry = rt.entry
	rt.tree = tree
	rt.tv:set_tree(tree)
	if #files == 0 then
		rt.entry = nil
		message({ state.kind == "conflict" and "No conflicts left" or "No changes" }, "No changes")
		return
	end
	local idx = prev_path and tree:find(prev_path, prev_kind)
	if not idx and prev_path then
		-- nearest remaining neighbour by path order
		local best
		for k, n in ipairs(tree.nodes) do
			if n.kind == "file" then
				best = best or k
				if n.path < prev_path then
					best = k
				end
			end
		end
		idx = best
	end
	idx = idx or tree:file_nodes()[1]
	rt.tv:goto_node(idx)
	local n = tree.nodes[idx]
	if not n then
		return
	end
	if initial then
		-- the kept diff line belongs to that file only (it may be gone now)
		local pos = state.main_pos
		state.main_pos = nil
		select_node(idx, pos and pos.path == n.path and pos or nil)
		return
	end
	-- refresh: reopen only when the selection changed in a way the view can't follow
	if n.kind == "file" and prev_entry and prev_entry.path == n.path then
		local f = n.file
		local same = f.old_sha == prev_entry.old_sha
			and f.status == prev_entry.status
			and f.old_path == prev_entry.old_path
			and f.new_sha == prev_entry.new_sha
		local editable = rt.view and f.worktree and not f.deleted
		if same or (editable and state.kind ~= "conflict" and f.old_sha == prev_entry.old_sha) then
			rt.entry = f
			return
		end
		if state.kind == "conflict" and rt.view then
			rt.entry = f
			return
		end
	end
	local cursor = rt.view and rt.view:cursor_line() or nil
	select_node(idx, cursor)
end

function M.refresh(initial)
	if not rt or state.kind == "log" then
		return
	end
	rt.list_token = next_token()
	local tok = rt.list_token
	if rt.tv and rt.tree then
		state.expanded = rt.tree:expanded_state()
	end
	list_files(function(files, err)
		if not rt or tok ~= rt.list_token then
			return
		end
		if not files then
			util.notify("git failed: " .. util.sanitize(err or "?"), vim.log.levels.ERROR)
			files = {}
		end
		apply_files(files, initial)
	end)
end

----------------------------------------------------------------------------------------
-- Session-local commands
----------------------------------------------------------------------------------------

local LOCAL_CMDS = {
	{ "dend", "DEnd" },
	{ "dview", "DView" },
	{ "dinfo", "DInfo" },
	{ "dnow", "DNow", "commit" },
	{ "dsingle", "DSingle", "commit" },
	{ "dcmp", "DCmp", "commit" },
	{ "dwork", "DWork", "commit" },
}

local function revisions_complete(arglead)
	if not rt then
		return {}
	end
	local out
	local done = false
	require("diff_view.status").revisions(rt.root, function(list)
		out = list
		done = true
	end)
	vim.wait(1000, function()
		return done
	end, 5)
	local res = {}
	for _, r in ipairs(out or {}) do
		if r:sub(1, #arglead) == arglead then
			res[#res + 1] = r
		end
	end
	return res
end

local function install_commands()
	local cmd = api.nvim_create_user_command
	cmd("DEnd", function()
		M.finish()
	end, { desc = "diff-view: end the session" })
	cmd("DView", function(a)
		M.set_view(a.args)
	end, {
		nargs = 1,
		complete = function()
			return { "single", "multiple" }
		end,
		desc = "diff-view: single or multiple view",
	})
	cmd("DInfo", function()
		M.info()
	end, { desc = "diff-view: branch/commit info" })
	if state.kind == "commit" then
		cmd("DNow", function()
			M.compare({ mode = "now" })
		end, { desc = "diff-view: HEAD against its parent" })
		cmd("DSingle", function(a)
			if a.args == "" then
				return M.pick_commit()
			end
			M.single(a.args)
		end, {
			nargs = "?",
			complete = function(arglead)
				return revisions_complete(arglead)
			end,
			desc = "diff-view: one commit against its parent",
		})
		cmd("DCmp", function(a)
			if #a.fargs ~= 2 then
				return util.notify("Usage: :dcmp <old> <new>", vim.log.levels.WARN)
			end
			for _, r in ipairs(a.fargs) do
				if r:sub(1, 1) == "-" then
					return util.notify("Not a revision: " .. util.sanitize(r), vim.log.levels.WARN)
				end
			end
			M.compare({ mode = "cmp", a = a.fargs[1], b = a.fargs[2] })
		end, {
			nargs = "*",
			complete = function(arglead)
				return revisions_complete(arglead)
			end,
			desc = "diff-view: compare two revisions",
		})
		cmd("DWork", function()
			M.compare({ mode = "working" })
		end, { desc = "diff-view: back to working changes" })
	end
	for _, c in ipairs(LOCAL_CMDS) do
		if not c[3] or c[3] == state.kind then
			keys.abbrev(c[1], c[2])
		end
	end
end

local function remove_commands()
	for _, c in ipairs(LOCAL_CMDS) do
		pcall(api.nvim_del_user_command, c[2])
		keys.unabbrev(c[1])
	end
end

----------------------------------------------------------------------------------------
-- Show / hide
----------------------------------------------------------------------------------------

local function side_buffer()
	if rt.tv then
		return rt.tv.buf
	end
	return rt.log_buf
end

-- Scroll position of the side menu, kept while it is closed so it reopens where it was.
local function remember_side_view()
	local win = rt and rt.layout.side_win
	if win and api.nvim_win_is_valid(win) then
		rt.side_view = api.nvim_win_call(win, vim.fn.winsaveview)
	end
end

-- Reopened side menu: cursor on what the main area shows (the tree buffer may have
-- been redrawn while hidden, which loses its cursor), scrolled as it was if that
-- row is still in view.
local function reveal_shown(win)
	local row
	if rt.tv and rt.tree then
		local idx = state.cursor_path and rt.tree:find(state.cursor_path, state.cursor_kind)
		if not idx then
			return
		end
		rt.tv:goto_node(idx)
		row = rt.tv.row_of[idx]
	elseif rt.log then
		row = rt.log:reveal_selected()
	end
	local v = rt.side_view
	if row and v and v.topline and row >= v.topline and row < v.topline + api.nvim_win_get_height(win) then
		api.nvim_win_call(win, function()
			vim.fn.winrestview({ topline = v.topline, topfill = v.topfill, lnum = row, col = 0 })
		end)
	end
	if rt.tv then
		rt.tv:update_sticky()
	end
end

-- The side window went away (toggled off or closed): drop what hangs off it,
-- such as the tree's sticky-header float.
local function side_closed()
	state.side_open = false
	if rt and rt.tv then
		rt.tv:close_sticky()
		rt.tv.win = nil
	end
end

function M.toggle_side(focus_only_open)
	if not rt then
		return
	end
	if rt.layout:side_open() then
		if focus_only_open then
			api.nvim_set_current_win(rt.layout.side_win)
			return
		end
		remember_side_view()
		rt.layout:close_side()
		side_closed()
		return
	end
	local win = rt.layout:open_side(side_buffer(), true)
	rt.layout:winbar(win, 1, side_title())
	if rt.tv then
		rt.tv:set_win(win)
	elseif rt.log then
		rt.log.win = win
	end
	reveal_shown(win)
	state.side_open = true
end

local function on_log_select(commit)
	if not rt then
		return
	end
	state.log_cursor = commit.hash
	local parent = commit.parents and commit.parents[1]
	local entry = {
		kind = "commit",
		path = commit.path,
		old_path = commit.old_path,
		status = parent and "M" or "A",
		worktree = false,
		old_ref = parent and (parent .. ":" .. (commit.old_path or commit.path)) or nil,
		new_ref = commit.hash .. ":" .. commit.path,
		added_file = parent == nil,
		commit = commit,
	}
	-- the first selection after a restore: the diff line kept for that commit
	local pos = rt.restore_pos
	rt.restore_pos = nil
	M.open_entry(entry, pos and pos.hash == commit.hash and pos or nil)
end

local function show()
	local o = opts()
	cache_clear()
	rt = { root = state.root, token = 0 }
	rt.layout = require("diff_view.layout").open(o)
	rt.catfile = git.catfile(state.root)
	rt.group = api.nvim_create_augroup("diff_view_session", { clear = true })
	install_commands()

	local side_win
	if state.kind == "log" then
		rt.restore_pos = state.main_pos
		state.main_pos = nil
		rt.log_buf = util.scratch("History")
		vim.bo[rt.log_buf].bufhidden = "hide"
		side_win = rt.layout:open_side(rt.log_buf, false)
		map_common(rt.log_buf, false)
		rt.layout:winbar(side_win, 1, KIND_TITLE.log)
		rt.log = require("diff_view.log").open({
			root = state.root,
			path = state.log_path,
			buf = rt.log_buf,
			win = side_win,
			opts = o,
			state = state.log_state,
			on_select = on_log_select,
			on_empty = function()
				util.notify("No history for this file", vim.log.levels.WARN)
				M.finish()
			end,
		})
		keys.map(rt.log_buf, "n", "<CR>", focus_main, { desc = "Focus diff" })
		keys.map(rt.log_buf, "n", "l", focus_main, { desc = "Focus diff" })
		keys.map(rt.log_buf, "n", "<Right>", focus_main, { desc = "Focus diff" })
		keys.map(rt.log_buf, "n", "<leader>j", function()
			rt.log:next_commit()
		end, { desc = "Next (older) commit" })
		keys.map(rt.log_buf, "n", "<leader>k", function()
			rt.log:prev_commit()
		end, { desc = "Previous (newer) commit" })
		for _, k in ipairs({ "i", "a", "o", "I", "A", "O", "c", "C", "s", "S", "x", "X", "d", "D", "p", "P", "r", "R", "J", "u", "<C-r>" }) do
			keys.map(rt.log_buf, "n", k, function() end, { desc = "diff-view: read-only" })
		end
		message({ "Loading history…" }, state.log_path)
	else
		rt.tree = require("diff_view.tree").build({}, {})
		rt.tv = require("diff_view.tree_view").new({
			root = state.root,
			tree = rt.tree,
			opts = o,
			empty_text = state.kind == "conflict" and "No conflicts" or "No changes",
			on_preview = function(idx)
				select_node(idx)
			end,
			on_open = function()
				focus_main()
			end,
			on_activate = function(idx)
				open_node(idx)
			end,
			on_marks = function()
				if rt and rt.view_kind == "pane" and state.cursor_kind == "dir" then
					local idx = rt.tv:current()
					if idx then
						select_node(idx)
					end
				end
			end,
		})
		side_win = rt.layout:open_side(rt.tv.buf, false)
		rt.tv:set_win(side_win)
		map_common(rt.tv.buf, false)
		rt.layout:winbar(side_win, 1, side_title())
		message({ "Loading…" }, comparison_label())
	end
	if state.side_open == false then
		rt.layout:close_side()
		side_closed()
		rt.side_view = state.side_view
	else
		api.nvim_set_current_win(side_win)
	end

	-- refresh on focus / writes inside the repository
	local refresh, _, close_refresh = util.debounce(o.refresh_debounce_ms, function()
		M.refresh(false)
	end)
	rt.close_refresh = close_refresh
	api.nvim_create_autocmd("FocusGained", { group = rt.group, callback = function()
		refresh()
	end })
	api.nvim_create_autocmd("BufWritePost", {
		group = rt.group,
		callback = function(ev)
			local name = api.nvim_buf_get_name(ev.buf)
			if rt and name:sub(1, #rt.root + 1) == rt.root .. "/" then
				refresh()
			end
		end,
	})
	-- leaving the session tab (also on the way to closing it): remember where the diff
	-- was, since a closed tab's windows can no longer be read
	api.nvim_create_autocmd("TabLeave", {
		group = rt.group,
		callback = function()
			if rt and not rt.closing and api.nvim_get_current_tabpage() == rt.layout.tab then
				rt.left_pos = capture_pos()
			end
		end,
	})
	api.nvim_create_autocmd("TabClosed", {
		group = rt.group,
		callback = function()
			if rt and not rt.layout:valid() and not rt.closing then
				vim.schedule(function()
					if rt and not rt.layout:valid() then
						M.hide()
					end
				end)
			end
		end,
	})
	api.nvim_create_autocmd("WinClosed", {
		group = rt.group,
		callback = function(ev)
			local win = tonumber(ev.match)
			-- during teardown the tree buffer's deletion closes the side window: keep
			-- the open / closed state save_state() recorded for the restore
			if rt and not rt.closing and win == rt.layout.side_win then
				remember_side_view()
				rt.layout.side_win = nil
				side_closed()
			end
		end,
	})

	if state.kind ~= "log" then
		M.refresh(true)
	end
end

local function save_state()
	if not rt or not state then
		return
	end
	if rt.tree and rt.tv then
		state.expanded = rt.tree:expanded_state()
		-- with the side menu closed there is no tree cursor to read (current() would
		-- give the first row): keep what select_node recorded, the item shown
		local idx = rt.layout:side_open() and rt.tv:current()
		if idx and rt.tree.nodes[idx] then
			state.cursor_path = rt.tree.nodes[idx].path
			state.cursor_kind = rt.tree.nodes[idx].kind
		end
	end
	if rt.log then
		local ok, st = pcall(rt.log.state, rt.log)
		state.log_state = ok and st or nil
	end
	-- closing the session tab: its windows are gone, use what leaving it recorded
	state.main_pos = capture_pos() or (not rt.layout:valid() and rt.left_pos) or nil
	state.side_open = rt.layout:side_open()
	remember_side_view()
	state.side_view = rt.side_view
end

local function teardown()
	if not rt then
		return
	end
	rt.closing = true
	pcall(function()
		require("diff_view.info").close()
	end)
	pcall(function()
		require("diff_view.help").close()
	end)
	close_view()
	if rt.tv then
		rt.tv:destroy()
	end
	if rt.log then
		pcall(rt.log.close, rt.log)
	end
	if rt.log_buf and api.nvim_buf_is_valid(rt.log_buf) then
		keys.unmap_buf(rt.log_buf)
	end
	rt.catfile:stop()
	if rt.close_refresh then
		rt.close_refresh()
	end
	pcall(api.nvim_del_augroup_by_id, rt.group)
	keys.unmap_all()
	remove_commands()
	rt.layout:close()
	if rt.log_buf and api.nvim_buf_is_valid(rt.log_buf) then
		pcall(api.nvim_buf_delete, rt.log_buf, { force = true })
	end
	rt = nil
	cache_clear()
	collectgarbage("step", 200)
end

----------------------------------------------------------------------------------------
-- Public entry points
----------------------------------------------------------------------------------------

--- Start a session of `kind` ("commit" | "conflict" | "log").
---@param kind "commit"|"conflict"|"log"
---@param o? { comparison?: table }  commit sessions: start on this comparison (e.g. { mode = "now" })
function M.start(kind, o)
	local dir, file = current_file_dir()
	git.toplevel(dir, function(root)
		if not root then
			return util.notify("Not a git repository", vim.log.levels.WARN)
		end
		local new_state = {
			kind = kind,
			root = root,
			comparison = (kind == "commit" and o and o.comparison) or { mode = "working" },
			view_mode = config.options.default_view,
			side_open = true,
		}
		local function go()
			if rt then
				save_state()
				teardown()
			end
			state = new_state
			show()
		end
		if kind == "log" then
			if not file then
				return util.notify("No history for this file", vim.log.levels.WARN)
			end
			local real = uv.fs_realpath(file) or file
			if real:sub(1, #root + 1) ~= root .. "/" then
				return util.notify("No history for this file", vim.log.levels.WARN)
			end
			new_state.log_path = real:sub(#root + 2)
			return go()
		elseif kind == "conflict" then
			return require("diff_view.status").conflicts(root, function(files)
				if not files or #files == 0 then
					return util.notify("No conflicts", vim.log.levels.INFO)
				end
				go()
			end)
		end
		go()
	end)
end

function M.hide()
	if not rt then
		return
	end
	save_state()
	teardown()
end

function M.toggle()
	if rt then
		-- hidden from inside: land on the diff's file and line in the tab you return to
		local target = in_session() and outside_target() or nil
		M.hide()
		if target then
			land(target)
		end
		return
	end
	if state then
		return show()
	end
	util.notify("No diff session")
end

--- :dend — forget everything, including marks.
function M.finish()
	if rt then
		teardown()
	end
	state = nil
	marks.clear()
end

function M.set_view(mode)
	if not rt then
		return
	end
	if mode ~= "single" and mode ~= "multiple" then
		return util.notify("Usage: :dview single|multiple", vim.log.levels.WARN)
	end
	if state.view_mode == mode then
		return
	end
	local cursor = rt.view and rt.view:cursor_line() or nil
	state.view_mode = mode
	local entry = rt.entry
	if not entry then
		return
	end
	if state.kind == "conflict" then
		M.open_conflict(entry, cursor)
	else
		M.open_entry(entry, cursor)
	end
end

function M.compare(c)
	if not rt or state.kind ~= "commit" then
		return
	end
	state.comparison = c
	state.cursor_path = nil
	state.expanded = {}
	rt.entry = nil
	close_view()
	message({ "Loading…" }, comparison_label())
	M.refresh(true)
end

--- `:dsingle <rev>`: the commit `rev` resolves to, against its first parent.
function M.single(rev)
	if not rt or state.kind ~= "commit" then
		return
	end
	rev = vim.trim(rev or "")
	local root = rt.root
	require("diff_view.status").commit_revs(root, rev, function(parent, commit)
		if not rt or rt.root ~= root then
			return
		end
		if not commit then
			return util.notify("Not a commit: " .. util.sanitize(rev), vim.log.levels.WARN)
		end
		M.compare({ mode = "single", label = commit:sub(1, 7), a_rev = parent, b_rev = commit })
	end)
end

local function commit_preview_lines(c, out)
	local lines = {
		("commit %s"):format(c.hash),
		("Author: %s"):format(c.author),
		("Date:   %s (%s)"):format(c.date, c.ago),
	}
	if c.refs ~= "" then
		lines[#lines + 1] = ("Refs:   %s"):format(c.refs)
	end
	lines[#lines + 1] = ""
	for line in (out or ""):gmatch("([^\n]*)\n?") do
		if not (line == "" and lines[#lines] == "") then -- one blank line at most
			lines[#lines + 1] = line
		end
	end
	while lines[#lines] == "" do
		lines[#lines] = nil
	end
	return vim.tbl_map(util.sanitize, lines)
end

--- `:dsingle` without an argument: pick one of HEAD's commits, newest first.
--- Uses the snacks.nvim picker when it is installed, otherwise vim.ui.select.
function M.pick_commit()
	if not rt or state.kind ~= "commit" then
		return
	end
	local root = rt.root
	local max = opts().commit_list_max
	require("diff_view.status").commit_list(root, max, function(list, err)
		if not rt or rt.root ~= root then
			return
		end
		if not list then
			return util.notify("git failed: " .. util.sanitize(err or "?"), vim.log.levels.ERROR)
		end
		if #list == 0 then
			return util.notify("No commits yet")
		end
		for _, c in ipairs(list) do
			c.author, c.refs, c.subject = util.sanitize(c.author), util.sanitize(c.refs), util.sanitize(c.subject)
		end
		local function choose(c)
			vim.schedule(function()
				if rt and rt.root == root then
					M.single(c.hash)
				end
			end)
		end
		local title = ("Commits (newest first%s)"):format(#list >= max and (", latest " .. max) or "")
		-- the commit :dsingle shows now: the list opens on its row
		local c0 = state.comparison
		local current = c0.mode == "single" and c0.b_rev or nil
		local current_idx
		for i, c in ipairs(list) do
			if c.hash == current then
				current_idx = i
				break
			end
		end
		local ok, snacks = pcall(require, "snacks")
		if ok and type(snacks) == "table" and snacks.picker and snacks.picker.pick then
			local items = {}
			for i, c in ipairs(list) do
				items[i] = {
					text = table.concat({ c.short, c.subject, c.author, c.refs, c.date }, " "),
					dv_commit = c,
				}
			end
			-- message and changed files, read when the item is first previewed
			local shown = {}
			snacks.picker.pick({
				title = title,
				items = items,
				on_show = function(picker)
					if not current_idx then
						return
					end
					-- by hash: the shown order is the list's while nothing is typed
					for i, item in ipairs(picker:items()) do
						if item.dv_commit and item.dv_commit.hash == current then
							picker.list:view(i)
							pcall(function()
								snacks.picker.actions.list_scroll_center(picker)
							end)
							return
						end
					end
					-- not matched yet (long list): land there on the next render
					picker.list:set_target(current_idx)
				end,
				format = function(item)
					local c = item.dv_commit
					local ret = {
						{ c.short, "DiffViewLogHash" },
						{ " " },
						{ c.date, "DiffViewLogDate" },
						{ " " },
					}
					if c.refs ~= "" then
						ret[#ret + 1] = { "(" .. c.refs .. ") ", "DiffViewLogBranch" }
					end
					ret[#ret + 1] = { c.subject }
					ret[#ret + 1] = { "  " .. c.author, "DiffViewLogAuthor" }
					return ret
				end,
				preview = function(ctx)
					local c = ctx.item.dv_commit
					local function put(lines)
						ctx.preview:reset()
						ctx.preview:set_lines(lines)
						ctx.preview:highlight({ ft = "git" })
						ctx.preview:set_title(c.short)
					end
					if shown[c.hash] then
						return put(shown[c.hash])
					end
					put(commit_preview_lines(c, "…"))
					git.run(root, {
						"show",
						"--no-color",
						"--no-ext-diff",
						"--no-textconv",
						"--stat=200",
						"--format=%B",
						"--end-of-options",
						c.hash,
						"--",
					}, {}, function(res)
						shown[c.hash] = commit_preview_lines(c, res.code == 0 and res.stdout or res.stderr)
						local okc, cur = pcall(function()
							return ctx.picker:current()
						end)
						if okc and cur and cur.dv_commit == c and not ctx.picker.closed then
							pcall(put, shown[c.hash])
						end
					end)
				end,
				confirm = function(picker, item)
					picker:close()
					if item then
						choose(item.dv_commit)
					end
				end,
			})
			return
		end
		vim.ui.select(list, {
			prompt = title,
			format_item = function(c)
				local refs = c.refs ~= "" and ("(" .. c.refs .. ") ") or ""
				-- vim.ui.select cannot start on a row: mark the shown commit instead
				local mark = c.hash == current and "  ← shown" or ""
				return ("%s %s %s%s  %s%s"):format(c.short, c.date, refs, c.subject, c.author, mark)
			end,
		}, function(c)
			if c then
				choose(c)
			end
		end)
	end)
end

function M.info()
	if not rt then
		return
	end
	local info = require("diff_view.info")
	if info.is_open() then
		return info.close()
	end
	local panes = rt.layout:panes()
	local c = vim.deepcopy(state.comparison)
	if c.mode == "now" or c.mode == "single" then
		c.a, c.b = c.a_rev, c.b_rev
	end
	info.toggle({
		kind = state.kind,
		root = rt.root,
		anchor_win = panes[1] or api.nvim_get_current_win(),
		comparison = c,
		commit = rt.log and rt.log:current() or nil,
		conflict_files = rt.files,
		view = state.view_mode,
	})
end

--- Panel names in number order, as the winbars show them.
local function panel_names()
	local names = { KIND_TITLE[state.kind] }
	local n = #rt.layout:panes()
	if rt.view_kind == "conflict" then
		vim.list_extend(names, n >= 3 and { "ours", "result", "theirs" } or { "file" })
	elseif rt.view_kind == "diff" and n >= 2 then
		vim.list_extend(names, { "old", "new" })
	elseif rt.view_kind == "pane" and state.cursor_kind == "dir" then
		names[#names + 1] = "folder summary"
	else
		names[#names + 1] = "diff"
	end
	return names
end

--- `<leader>/`: the keys that work here (this panel's first), then the commands.
function M.help()
	if not rt then
		return
	end
	local help = require("diff_view.help")
	if help.is_open() then
		return help.close()
	end
	local win = api.nvim_get_current_win()
	local panel = "pane"
	if win == rt.layout.side_win then
		panel = state.kind == "log" and "log" or "tree"
	elseif rt.view_kind == "diff" or rt.view_kind == "conflict" then
		panel = rt.view_kind
	end
	help.open({
		kind = state.kind,
		view = state.view_mode,
		panel = panel,
		-- the single view puts your real file in the pane only for working changes
		editable = state.kind == "commit" and state.comparison.mode == "working",
		panels = panel_names(),
		title = ("diff-view · %s · %s view"):format(comparison_label(), state.view_mode),
	})
end

--- Text for :DiffViewInfo.
function M.describe()
	local lines = {
		"diff-view backend: " .. require("diff_view.engine").backend(),
		require("diff_view.kitty").describe(),
	}
	if not state then
		lines[#lines + 1] = "No diff session"
	else
		lines[#lines + 1] = ("session: %s (%s), %s view, %s"):format(
			state.kind,
			comparison_label(),
			state.view_mode,
			rt and "shown" or "hidden"
		)
		lines[#lines + 1] = "repository: " .. state.root
		lines[#lines + 1] = "marks: " .. marks.count()
	end
	return lines
end

M._state = function()
	return state, rt
end

return M

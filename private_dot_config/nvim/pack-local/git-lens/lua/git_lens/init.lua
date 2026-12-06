-- git-lens: blame as virtual lines above each function/class/method
-- and above the cursor line.
--
-- Flow: a HEAD check (`git rev-parse`) on attach, BufEnter, FocusGained and
-- BufWritePost; when HEAD or the path changed, the file is blamed at HEAD once
-- (blame.load). Edits never run git: the HEAD blame is mapped onto the buffer
-- text with an in-process diff (blame.remap), debounced.
local api = vim.api
local uv = vim.uv
local blame = require("git_lens.blame")
local blocks = require("git_lens.blocks")
local format = require("git_lens.format")
local util = require("pack_local.util")

local M = {}

local ns_block = api.nvim_create_namespace("git_lens_block")
local ns_cur = api.nvim_create_namespace("git_lens_current")
local augroup = api.nvim_create_augroup("git_lens", { clear = true })

---@class GitLensConfig
local defaults = {
	enabled = true,
	max_lines = 20000, -- skip larger buffers
	debounce_ms = 150, -- remap after edits, HEAD check after enter/focus/write
	cache_threshold_ms = 50, -- persist blame results slower than this
	margin = 1.0, -- extra screens rendered above/below the view
}

---@type GitLensConfig
M.config = vim.deepcopy(defaults)

---@class GitLensBufState
---@field status? "ok"|"norepo"|"untracked" nil until the first HEAD check answers
---@field recheck? boolean retry a norepo/untracked buffer on its next BufEnter
---@field check_seq integer bumped by each HEAD check; older answers are ignored
---@field base? GitLensBase blame of the file at HEAD
---@field id? string "<root>\0<head>\0<path>" of `base`
---@field loading? string id of the load in flight
---@field load_seq integer bumped by each load; superseded output is never parsed
---@field procs vim.SystemObj[] processes of the load in flight
---@field blame? GitLensBlame `base` mapped onto the buffer at changedtick `tick`
---@field tick? integer
---@field remap_pending? boolean a remap is scheduled
---@field blocks table<integer, integer> start_row -> end_row (0-based)
---@field block_marks table<integer, integer> start_row -> extmark id
---@field block_sha table<integer, string> start_row -> sha of most recent commit
---@field covered table<integer, integer[]> window -> { top, bot } rows already walked
---@field cur_row? integer 0-based row holding the current-line mark
---@field cur_win? integer window the current-line mark was rendered for
---@field cur_mark? integer extmark id of the current-line mark
---@field remap fun() debounced remap
---@field check fun() debounced HEAD check
---@field close fun() closes both debounce timers

---@type table<integer, GitLensBufState>
local state = {}

-- Buffers paused by another plugin (diff-view shows its own decorations there).
local paused = {} ---@type table<integer, true>

local function eligible(buf)
	if paused[buf] or not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
		return false
	end
	local name = api.nvim_buf_get_name(buf)
	if name == "" or name:find("://", 1, true) then
		return false
	end
	if api.nvim_buf_line_count(buf) > M.config.max_lines then
		return false
	end
	local st = uv.fs_stat(name)
	return st ~= nil and st.type == "file"
end

--- Most recent commit touching rows [sr, er] (0-based).
---@return string|nil sha
local function block_commit(b, sr, er)
	local best, best_t
	for l = sr + 1, er + 1 do
		local s = b.lines[l]
		if s then
			if s == format.ZERO then
				return s
			end
			local c = b.commits[s]
			local t = c and c.time or 0
			if not best_t or t > best_t then
				best, best_t = s, t
			end
		end
	end
	return best
end

local function vline(text, hl)
	return { { { text, hl } } }
end

local function place(buf, ns, row, lines, id)
	return api.nvim_buf_set_extmark(buf, ns, row, 0, {
		id = id,
		virt_lines = lines,
		virt_lines_above = true,
		virt_lines_overflow = "trunc",
		priority = 10,
	})
end

local function remove_block_mark(buf, st, row)
	local id = st.block_marks[row]
	if id then
		api.nvim_buf_del_extmark(buf, ns_block, id)
		st.block_marks[row] = nil
	end
end

local function place_block_mark(buf, st, row)
	local sha = st.block_sha[row]
	if not sha or row == st.cur_row then
		return
	end
	local text = format.text(sha, st.blame.commits[sha])
	st.block_marks[row] = place(buf, ns_block, row, vline(text, "GitLensBlock"), st.block_marks[row])
end

--- True when the mapped blame matches the buffer text. Otherwise rows are stale
--- (the text changed since the last remap): nothing may be placed from them,
--- and a remap is scheduled if none is.
---@param st GitLensBufState
local function ready(buf, st)
	if not st.blame or not M.config.enabled then
		return false
	end
	if api.nvim_buf_get_changedtick(buf) == st.tick then
		return true
	end
	if not st.remap_pending then
		st.remap_pending = true
		st.remap()
	end
	return false
end

--- Render block headers for a window's visible range (plus margin). Only rows
--- this window has not walked since the last full render are searched.
local function render_blocks(buf, win)
	local st = state[buf]
	if not st or not ready(buf, st) then
		return
	end
	local top, bot = vim.fn.line("w0", win) - 1, vim.fn.line("w$", win) - 1
	local pad = math.floor((bot - top + 1) * M.config.margin)
	top = math.max(0, top - pad)
	bot = math.min(api.nvim_buf_line_count(buf) - 1, bot + pad)
	local cov = st.covered[win]
	local ranges
	if not cov then
		ranges = { { top, bot } }
	elseif top >= cov[1] and bot <= cov[2] then
		return
	else
		ranges = { { top, math.min(bot, cov[1] - 1) }, { math.max(top, cov[2] + 1), bot } }
	end
	local ok, found = pcall(blocks.find_ranges, buf, ranges)
	if not ok then
		return
	end
	if cov and bot >= cov[1] - 1 and top <= cov[2] + 1 then
		cov[1], cov[2] = math.min(cov[1], top), math.max(cov[2], bot)
	else
		st.covered[win] = { top, bot }
	end
	for sr, er in pairs(found) do
		if st.blocks[sr] ~= er then
			st.blocks[sr] = er
			st.block_sha[sr] = block_commit(st.blame, sr, er)
			remove_block_mark(buf, st, sr)
			place_block_mark(buf, st, sr)
		end
	end
end

--- Render the current-line mark for the window's cursor. O(1) apart from extmark
--- calls; nothing to do while the cursor stays on the same row of the same window.
local function render_current(buf, win)
	local st = state[buf]
	if not st or not ready(buf, st) then
		return
	end
	local row = api.nvim_win_get_cursor(win)[1] - 1
	if row == st.cur_row and win == st.cur_win then
		return
	end
	local prev = st.cur_row
	st.cur_row, st.cur_win = row, win
	if prev and prev ~= row then
		place_block_mark(buf, st, prev) -- restore a header hidden by the previous cursor line
	end
	remove_block_mark(buf, st, row)

	local sha = st.blame.lines[row + 1]
	if not sha then
		if st.cur_mark then
			api.nvim_buf_del_extmark(buf, ns_cur, st.cur_mark)
			st.cur_mark = nil
		end
		return
	end
	local lines = {}
	local bsha = st.block_sha[row]
	if bsha and bsha ~= sha then
		lines[#lines + 1] = { { format.text(bsha, st.blame.commits[bsha]), "GitLensBlock" } }
	end
	lines[#lines + 1] = { { format.text(sha, st.blame.commits[sha]), "GitLensCurrent" } }
	st.cur_mark = place(buf, ns_cur, row, lines, st.cur_mark)

	-- Virtual lines above the window's top line are hidden unless topfill shows them.
	if vim.fn.line("w0", win) == row + 1 then
		api.nvim_win_call(win, function()
			local view = vim.fn.winsaveview()
			if view.topfill < #lines then
				vim.fn.winrestview({ topfill = #lines })
			end
		end)
	end
end

--- Remove the marks and forget what was rendered. `full` also clears marks the
--- state does not know about (used when turning off or detaching).
local function clear(buf, full)
	local st = state[buf]
	if api.nvim_buf_is_valid(buf) then
		api.nvim_buf_clear_namespace(buf, ns_block, 0, -1)
		if full or not st then
			api.nvim_buf_clear_namespace(buf, ns_cur, 0, -1)
		elseif st.cur_mark then
			api.nvim_buf_del_extmark(buf, ns_cur, st.cur_mark) -- the only mark in ns_cur
		end
	end
	if st then
		st.blocks, st.block_marks, st.block_sha, st.covered = {}, {}, {}, {}
		st.cur_row, st.cur_win, st.cur_mark = nil, nil, nil
	end
end

local function windows_of(buf)
	local out = {}
	for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
		if api.nvim_win_get_buf(win) == buf then
			out[#out + 1] = win
		end
	end
	return out
end

local function render_all(buf)
	clear(buf)
	local cur = api.nvim_get_current_win()
	for _, win in ipairs(windows_of(buf)) do
		render_blocks(buf, win)
	end
	if api.nvim_win_get_buf(cur) == buf then
		render_current(buf, cur)
	end
end

--- Map the HEAD blame onto the current buffer text and re-render. No git.
local function remap(buf)
	local st = state[buf]
	if not st then
		return
	end
	st.remap_pending = false
	if not st.base or not M.config.enabled or not api.nvim_buf_is_valid(buf) then
		return
	end
	local tick = api.nvim_buf_get_changedtick(buf)
	if st.blame and st.tick == tick then
		return
	end
	st.tick = tick
	if api.nvim_buf_line_count(buf) > M.config.max_lines then
		-- Grew too large to follow: drop the marks rather than leave them misplaced.
		if st.blame then
			st.blame = nil
			clear(buf)
		end
		return
	end
	local bo = vim.bo[buf]
	local lines = blame.remap(st.base, api.nvim_buf_get_lines(buf, 0, -1, false), {
		dos = bo.fileformat == "dos",
		bomb = bo.bomb,
		eol = bo.eol,
	})
	st.blame = { lines = lines, commits = st.base.commits }
	render_all(buf)
end

--- Stop the load in flight (if any).
local function kill(st)
	for _, p in ipairs(st.procs) do
		pcall(p.kill, p, "sigterm")
	end
	st.procs, st.loading = {}, nil
end

--- Nothing to blame (not a repo, no commits, not in HEAD): show nothing.
local function unblamed(buf, st, status)
	kill(st)
	st.status, st.base, st.id, st.blame, st.tick = status, nil, nil, nil, nil
	clear(buf, true)
end

--- Blame the file at HEAD (or read it from the disk cache), then remap.
local function load(buf, st, root, head, rel, id)
	kill(st)
	st.load_seq = st.load_seq + 1
	local seq = st.load_seq
	st.loading = id
	st.procs = blame.load({
		root = root,
		head = head,
		rel = rel,
		cache_threshold_ms = M.config.cache_threshold_ms,
		alive = function()
			return state[buf] == st and st.load_seq == seq and api.nvim_buf_is_valid(buf)
		end,
	}, function(base)
		st.procs, st.loading = {}, nil
		if not base then
			return unblamed(buf, st, "untracked")
		end
		st.base, st.id, st.status, st.tick = base, id, "ok", nil
		remap(buf)
	end)
end

--- Ask git for the repo root and HEAD; load a new blame only when HEAD or the
--- file's repo path changed.
local function check(buf)
	local st = state[buf]
	if not st or not M.config.enabled or not eligible(buf) then
		return
	end
	st.recheck = false
	st.check_seq = st.check_seq + 1
	local seq = st.check_seq
	local name = api.nvim_buf_get_name(buf)
	blame.head(vim.fs.dirname(name), function(root, head)
		if state[buf] ~= st or st.check_seq ~= seq or not api.nvim_buf_is_valid(buf) then
			return
		end
		if not root or not head then
			return unblamed(buf, st, "norepo")
		end
		local rel = vim.fs.relpath(root, uv.fs_realpath(name) or name)
		if not rel then
			return unblamed(buf, st, "untracked")
		end
		local id = root .. "\0" .. head .. "\0" .. rel
		if id == st.id then
			kill(st) -- e.g. HEAD moved back while another revision was loading
			st.status = "ok"
		elseif id ~= st.loading then
			load(buf, st, root, head, rel, id)
		end
	end)
end

local function attach(buf)
	if state[buf] or not eligible(buf) then
		return
	end
	local st = { check_seq = 0, load_seq = 0, procs = {}, blocks = {}, block_marks = {}, block_sha = {}, covered = {} }
	local close_remap, close_check, _
	st.remap, _, close_remap = util.debounce(M.config.debounce_ms, function()
		remap(buf)
	end)
	st.check, _, close_check = util.debounce(M.config.debounce_ms, function()
		check(buf)
	end)
	st.close = function()
		close_remap()
		close_check()
	end
	state[buf] = st
	check(buf)
end

local function detach(buf)
	local st = state[buf]
	if st then
		state[buf] = nil
		st.close()
		kill(st)
	end
end

local function shown(buf)
	return #vim.fn.win_findbuf(buf) > 0
end

local function create_autocmds()
	api.nvim_clear_autocmds({ group = augroup })
	api.nvim_create_autocmd("BufWinEnter", {
		group = augroup,
		callback = function(ev)
			if M.config.enabled then
				attach(ev.buf)
			end
		end,
	})
	api.nvim_create_autocmd("BufEnter", {
		group = augroup,
		callback = function(ev)
			if not M.config.enabled then
				return
			end
			local st = state[ev.buf]
			if not st then
				return attach(ev.buf)
			end
			-- status nil: the first check or load is still running.
			if st.status == "ok" or st.recheck then
				st.check()
			end
			if st.blame then
				local win = api.nvim_get_current_win()
				if api.nvim_buf_get_changedtick(ev.buf) ~= st.tick then
					remap(ev.buf)
				else
					render_blocks(ev.buf, win)
					render_current(ev.buf, win)
				end
			end
		end,
	})
	api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
		group = augroup,
		callback = function(ev)
			local st = state[ev.buf]
			if st and st.base and M.config.enabled then
				st.remap_pending = true
				st.remap()
			end
		end,
	})
	api.nvim_create_autocmd({ "BufWritePost", "BufFilePost" }, {
		group = augroup,
		callback = function(ev)
			if not M.config.enabled then
				return
			end
			local st = state[ev.buf]
			if not st then
				if shown(ev.buf) then
					attach(ev.buf) -- e.g. a new file now exists on disk
				end
				return
			end
			-- Retry even "not a repo"/"untracked": the write may follow `git init` or `git add`.
			blame.forget(vim.fs.dirname(api.nvim_buf_get_name(ev.buf)))
			st.recheck = true
			st.check()
			-- Writing bumps changedtick (it resets 'modified'): remap now so the
			-- next cursor move does not wait for the debounce.
			if st.blame and api.nvim_buf_get_changedtick(ev.buf) ~= st.tick then
				remap(ev.buf)
			end
		end,
	})
	api.nvim_create_autocmd("FocusGained", {
		group = augroup,
		callback = function()
			if not M.config.enabled then
				return
			end
			blame.forget()
			for _, st in pairs(state) do
				st.recheck = true -- hidden buffers check on their next BufEnter
			end
			for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
				local st = state[api.nvim_win_get_buf(win)]
				if st then
					st.check()
				end
			end
		end,
	})
	api.nvim_create_autocmd("CursorMoved", {
		group = augroup,
		callback = function(ev)
			if state[ev.buf] then
				render_current(ev.buf, api.nvim_get_current_win())
			end
		end,
	})
	api.nvim_create_autocmd("WinScrolled", {
		group = augroup,
		callback = function()
			for key in pairs(vim.v.event) do
				local win = tonumber(key)
				if win and api.nvim_win_is_valid(win) then
					local buf = api.nvim_win_get_buf(win)
					if state[buf] then
						render_blocks(buf, win)
					end
				end
			end
		end,
	})
	api.nvim_create_autocmd("FileType", {
		group = augroup,
		callback = function(ev)
			local st = state[ev.buf]
			if st and st.blame then
				render_all(ev.buf) -- block detection depends on the parser
			end
		end,
	})
	api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, {
		group = augroup,
		callback = function(ev)
			detach(ev.buf)
		end,
	})
end

local function set_highlights()
	api.nvim_set_hl(0, "GitLensBlock", { link = "Comment", default = true })
	api.nvim_set_hl(0, "GitLensCurrent", { link = "Comment", default = true })
end

--- Attach buffers shown in a window; the others attach on BufEnter.
local function attach_shown()
	for _, win in ipairs(api.nvim_list_wins()) do
		attach(api.nvim_win_get_buf(win))
	end
end

---@param opts? GitLensConfig
function M.setup(opts)
	M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	set_highlights()
	create_autocmds()
	-- Also defined in plugin/; repeated here so it exists however the plugin was loaded.
	api.nvim_create_user_command("GitLensToggle", M.toggle, { desc = "Toggle git blame virtual lines", force = true })
	api.nvim_create_autocmd("ColorScheme", { group = augroup, callback = set_highlights })
	if M.config.enabled then
		attach_shown()
	end
end

function M.enable()
	M.config.enabled = true
	attach_shown()
end

function M.disable()
	M.config.enabled = false
	for buf in pairs(state) do
		clear(buf, true)
		detach(buf)
	end
end

--- Hide blame lines for `buf` until resume(buf) (used by diff-view panes).
---@param buf integer
function M.pause(buf)
	paused[buf] = true
	if state[buf] then
		clear(buf, true)
		detach(buf)
	end
end

--- Undo pause(buf); re-attaches when the buffer is shown and git-lens is enabled.
---@param buf integer
function M.resume(buf)
	if not paused[buf] then
		return
	end
	paused[buf] = nil
	if M.config.enabled and api.nvim_buf_is_valid(buf) and #vim.fn.win_findbuf(buf) > 0 then
		attach(buf)
	end
end

function M.toggle()
	if M.config.enabled then
		M.disable()
	else
		M.enable()
	end
end

--- For tests: inspect rendered virtual lines.
function M._debug(buf)
	local function collect(ns)
		local out = {}
		if not api.nvim_buf_is_valid(buf) then
			return out
		end
		for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
			local texts = {}
			for _, vl in ipairs(m[4].virt_lines or {}) do
				texts[#texts + 1] = vl[1][1]
			end
			out[#out + 1] = { row = m[2], lines = texts }
		end
		table.sort(out, function(a, b)
			return a.row < b.row
		end)
		return out
	end
	return { blocks = collect(ns_block), current = collect(ns_cur), state = state[buf] }
end

--- For tests and benchmarks: handlers normally driven by autocmds.
M._internal = { render_blocks = render_blocks, render_current = render_current, remap = remap, check = check }

return M

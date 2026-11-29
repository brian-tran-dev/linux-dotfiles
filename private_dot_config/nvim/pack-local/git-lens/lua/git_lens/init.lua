-- git-lens: blame as virtual lines above each function/class/method
-- and above the cursor line.
local api = vim.api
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
	debounce_ms = 150, -- re-blame after edits
	cache_threshold_ms = 50, -- persist blame results slower than this
	margin = 1.0, -- extra screens rendered above/below the view
}

---@type GitLensConfig
M.config = vim.deepcopy(defaults)

---@class GitLensBufState
---@field blame? GitLensBlame
---@field seq integer
---@field blocks table<integer, integer> start_row -> end_row (0-based)
---@field block_marks table<integer, integer> start_row -> extmark id
---@field block_sha table<integer, string> start_row -> sha of most recent commit
---@field cur_row? integer 0-based row holding the current-line mark
---@field reblame fun()
---@field cancel fun()

---@type table<integer, GitLensBufState>
local state = {}

local function eligible(buf)
	if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
		return false
	end
	local name = api.nvim_buf_get_name(buf)
	if name == "" or name:find("://", 1, true) then
		return false
	end
	if api.nvim_buf_line_count(buf) > M.config.max_lines then
		return false
	end
	local st = vim.uv.fs_stat(name)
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
		pcall(api.nvim_buf_del_extmark, buf, ns_block, id)
		st.block_marks[row] = nil
	end
end

local function place_block_mark(buf, st, row)
	local sha = st.block_sha[row]
	if not sha or row == st.cur_row then
		return
	end
	st.block_marks[row] = place(buf, ns_block, row, vline(format.text(sha, st.blame.commits[sha]), "GitLensBlock"))
end

--- Render block headers for a window's visible range (plus margin).
local function render_blocks(buf, win)
	local st = state[buf]
	if not st or not st.blame or not M.config.enabled then
		return
	end
	local view = api.nvim_win_call(win, function()
		return { vim.fn.line("w0") - 1, vim.fn.line("w$") - 1 }
	end)
	local top, bot = view[1], view[2]
	local pad = math.floor((bot - top + 1) * M.config.margin)
	top = math.max(0, top - pad)
	bot = math.min(api.nvim_buf_line_count(buf) - 1, bot + pad)
	local ok, found = pcall(blocks.find, buf, top, bot)
	if not ok then
		return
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

--- Render the current-line mark for the window's cursor. O(1) apart from extmark calls.
local function render_current(buf, win)
	local st = state[buf]
	if not st or not st.blame or not M.config.enabled then
		return
	end
	local row = api.nvim_win_get_cursor(win)[1] - 1
	local prev = st.cur_row
	st.cur_row = row
	if prev and prev ~= row then
		place_block_mark(buf, st, prev) -- restore a header hidden by the previous cursor line
	end
	remove_block_mark(buf, st, row)

	local sha = st.blame.lines[row + 1]
	if not sha then
		api.nvim_buf_clear_namespace(buf, ns_cur, 0, -1)
		return
	end
	local lines = {}
	local bsha = st.block_sha[row]
	if bsha and bsha ~= sha then
		lines[#lines + 1] = { { format.text(bsha, st.blame.commits[bsha]), "GitLensBlock" } }
	end
	lines[#lines + 1] = { { format.text(sha, st.blame.commits[sha]), "GitLensCurrent" } }
	api.nvim_buf_clear_namespace(buf, ns_cur, 0, -1)
	place(buf, ns_cur, row, lines)

	-- Virtual lines above the window's top line are hidden unless topfill shows them.
	api.nvim_win_call(win, function()
		if vim.fn.line("w0") == row + 1 then
			local view = vim.fn.winsaveview()
			if view.topfill < #lines then
				vim.fn.winrestview({ topfill = #lines })
			end
		end
	end)
end

local function clear(buf)
	if api.nvim_buf_is_valid(buf) then
		api.nvim_buf_clear_namespace(buf, ns_block, 0, -1)
		api.nvim_buf_clear_namespace(buf, ns_cur, 0, -1)
	end
	local st = state[buf]
	if st then
		st.blocks, st.block_marks, st.block_sha, st.cur_row = {}, {}, {}, nil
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

local function run_blame(buf)
	local st = state[buf]
	if not st or not M.config.enabled or not eligible(buf) then
		return
	end
	st.seq = st.seq + 1
	local seq = st.seq
	local content = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n"
	blame.run({
		file = api.nvim_buf_get_name(buf),
		content = content,
		cache_threshold_ms = M.config.cache_threshold_ms,
	}, function(result)
		if not state[buf] or state[buf].seq ~= seq or not api.nvim_buf_is_valid(buf) then
			return -- stale or buffer gone
		end
		st.blame = result
		if result then
			render_all(buf)
		else
			clear(buf)
		end
	end)
end

local function attach(buf)
	if state[buf] or not eligible(buf) then
		return
	end
	local st = { seq = 0, blocks = {}, block_marks = {}, block_sha = {} }
	st.reblame, st.cancel = util.debounce(M.config.debounce_ms, function()
		run_blame(buf)
	end)
	state[buf] = st
	run_blame(buf)
end

local function detach(buf)
	local st = state[buf]
	if st then
		st.cancel()
		state[buf] = nil
	end
end

local function create_autocmds()
	api.nvim_clear_autocmds({ group = augroup })
	api.nvim_create_autocmd({ "BufEnter", "BufWinEnter" }, {
		group = augroup,
		callback = function(ev)
			if M.config.enabled then
				attach(ev.buf)
			end
		end,
	})
	api.nvim_create_autocmd({ "BufWritePost", "TextChanged", "TextChangedI" }, {
		group = augroup,
		callback = function(ev)
			local st = state[ev.buf]
			if st and M.config.enabled then
				st.reblame()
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

---@param opts? GitLensConfig
function M.setup(opts)
	M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	set_highlights()
	create_autocmds()
	-- Also defined in plugin/; repeated here so it exists however the plugin was loaded.
	api.nvim_create_user_command("GitLensToggle", M.toggle, { desc = "Toggle git blame virtual lines", force = true })
	api.nvim_create_autocmd("ColorScheme", { group = augroup, callback = set_highlights })
	if M.config.enabled then
		for _, buf in ipairs(api.nvim_list_bufs()) do
			if api.nvim_buf_is_loaded(buf) then
				attach(buf)
			end
		end
	end
end

function M.enable()
	M.config.enabled = true
	for _, buf in ipairs(api.nvim_list_bufs()) do
		if api.nvim_buf_is_loaded(buf) then
			attach(buf)
		end
	end
end

function M.disable()
	M.config.enabled = false
	for buf in pairs(state) do
		clear(buf)
		detach(buf)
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

return M

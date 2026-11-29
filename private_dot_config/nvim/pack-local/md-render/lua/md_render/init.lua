-- md-render: fast markdown rendering (headings, checkboxes, lists, code blocks,
-- quotes/callouts, rules, links, aligned tables).
--
-- Architecture (see specs/performance.md):
--   * scan    : whole-buffer block scan (Rust or Lua), redone 120 ms after edits
--   * render  : only visible rows (+margin); newly exposed rows on WinScrolled
--   * tables  : measured once per scan, cached by content
--   * cursor  : CursorMoved only re-renders the old and new cursor line
local api = vim.api
local backend = require("md_render.backend")
local render = require("md_render.render")
local util = require("pack_local.util")
local K = require("md_render.scan").K

local M = {}

local cfg = vim.deepcopy(require("md_render.config"))
local states = {} ---@type table<integer, table>
local enabled = true
local group = api.nvim_create_augroup("md_render", { clear = true })

--- Conceal mode used for table widths in this window.
local function conceal_mode(buf, win)
	if not vim.treesitter.highlighter.active[buf] then
		return 0
	end
	local cl = vim.wo[win].conceallevel
	return (cl >= 2) and 2 or (cl == 1 and 1 or 0)
end

-- mode() → the letter 'concealcursor' uses for that mode.
local mode_key = { n = "n", i = "i", R = "i", v = "v", V = "v", ["\22"] = "v", s = "v", S = "v", ["\19"] = "v", c = "c" }

--- True when Neovim shows the cursor line's raw text in `win`: the current mode
--- is not listed in 'concealcursor' (e.g. vim-pencil sets it to "c", so the
--- line is raw in normal/insert/visual mode).
local function anti_enabled(win)
	if not cfg.anti_conceal then
		return false
	end
	local key = mode_key[vim.fn.mode():sub(1, 1)] or "n"
	return not vim.wo[win].concealcursor:find(key, 1, true)
end

local function windows_of(buf)
	local wins = {}
	for _, win in ipairs(api.nvim_list_wins()) do
		if api.nvim_win_get_buf(win) == buf then
			wins[#wins + 1] = win
		end
	end
	return wins
end

--- Table spans + cached layouts, computed lazily per scan.
local function make_layout_for(buf, st)
	return function(row)
		local span = st.table_of[row]
		if not span then
			return nil
		end
		local layout = st.layouts[span[1]]
		if layout then
			return layout
		end
		local rows = api.nvim_buf_get_lines(buf, span[1], span[2] + 1, false)
		local win = api.nvim_get_current_win()
		if api.nvim_win_get_buf(win) ~= buf then
			win = windows_of(buf)[1] or win
		end
		local mode = conceal_mode(buf, win)
		local key = mode .. "\0" .. st.icon_w .. "\0" .. table.concat(rows, "\n")
		layout = st.cache[key]
		if not layout then
			local flat = backend.table(rows, mode, st.icon_w)
			layout = { s = span[1], rows = {}, W = {}, aligns = {} }
			local k = 1
			while k <= #flat do
				local r, ncols = flat[k], 0
				local cell = {
					cs = flat[k + 1],
					ce = flat[k + 2],
					wc = flat[k + 3],
					wr = flat[k + 4],
					kind = flat[k + 5],
					dash = flat[k + 7],
					links = {},
				}
				local align, nl = flat[k + 6], flat[k + 8]
				for j = 1, nl do
					cell.links[j] = { flat[k + 8 + 2 * j - 1], flat[k + 8 + 2 * j] }
				end
				k = k + 9 + 2 * nl
				local list = layout.rows[r]
				if not list then
					list = {}
					layout.rows[r] = list
				end
				list[#list + 1] = cell
				ncols = #list
				if cell.wc > (layout.W[ncols] or 0) then
					layout.W[ncols] = cell.wc
				end
				if cell.kind == 1 then
					layout.aligns[ncols] = align
				end
			end
			st.cache_size = st.cache_size + 1
			if st.cache_size > 64 then
				st.cache, st.cache_size = {}, 1
			end
			st.cache[key] = layout
		end
		-- `s` is relative to where this table currently starts
		layout = setmetatable({ s = span[1] }, { __index = layout })
		st.layouts[span[1]] = layout
		return layout
	end
end

local function rescan(buf, st)
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	st.info = backend.scan(lines)
	st.tick = api.nvim_buf_get_changedtick(buf)
	st.table_of, st.layouts, st.rendered = {}, {}, {}
	local n = #lines
	local row = 0
	while row < n do
		local b = row * 4
		if st.info[b + 1] == K.TABLE and st.info[b + 2] == 1 then
			local e = row + 1 -- delimiter row
			while e + 1 < n and st.info[(e + 1) * 4 + 1] == K.TABLE and st.info[(e + 1) * 4 + 2] == 0 do
				e = e + 1
			end
			local span = { row, e }
			for r = row, e do
				st.table_of[r] = span
			end
			row = e + 1
		else
			row = row + 1
		end
	end
	api.nvim_buf_clear_namespace(buf, render.ns, 0, -1)
end

local function render_win(buf, st, win)
	-- Lines moved since the last scan: wait for the debounced rescan.
	if api.nvim_buf_get_changedtick(buf) ~= st.tick then
		return
	end
	local top = vim.fn.line("w0", win) - 1
	local bot = vim.fn.line("w$", win) - 1
	local first = math.max(0, top - cfg.margin)
	local last = math.min(api.nvim_buf_line_count(buf) - 1, bot + cfg.margin)
	local cursor = api.nvim_win_get_cursor(win)[1] - 1
	local anti_ok = anti_enabled(win) and win == api.nvim_get_current_win()
	for row = first, last do
		if not st.rendered[row] then
			local anti = anti_ok and row == cursor
			render.line(buf, st, row, anti)
			st.rendered[row] = true
			if anti then
				st.anti_row = row
			end
		end
	end
end

local function render_visible(buf, st)
	for _, win in ipairs(windows_of(buf)) do
		render_win(buf, st, win)
	end
end

local function set_conceal(win)
	if vim.w[win].md_render_prev_cl == nil then
		vim.w[win].md_render_prev_cl = vim.wo[win].conceallevel
	end
	vim.wo[win][0].conceallevel = cfg.conceallevel
end

local function restore_conceal(win)
	local prev = vim.w[win].md_render_prev_cl
	if prev ~= nil and api.nvim_win_is_valid(win) then
		vim.wo[win][0].conceallevel = prev
		vim.w[win].md_render_prev_cl = nil
	end
end

local function on_cursor(buf, st)
	local win = api.nvim_get_current_win()
	if api.nvim_win_get_buf(win) ~= buf then
		return
	end
	if api.nvim_buf_get_changedtick(buf) ~= st.tick then
		return -- stale scan; the pending rescan re-renders everything
	end
	-- nil when the cursor line is concealed in the current mode (render it normally).
	local row = anti_enabled(win) and (api.nvim_win_get_cursor(win)[1] - 1) or nil
	if row == st.anti_row then
		return
	end
	local old = st.anti_row
	st.anti_row = row
	if old and st.rendered[old] then
		render.line(buf, st, old, false)
	end
	if row and st.rendered[row] then
		render.line(buf, st, row, true)
	end
end

function M.detach(buf)
	local st = states[buf]
	if not st then
		return
	end
	st.cancel()
	pcall(api.nvim_del_augroup_by_id, st.group)
	if api.nvim_buf_is_valid(buf) then
		api.nvim_buf_clear_namespace(buf, render.ns, 0, -1)
		for _, win in ipairs(windows_of(buf)) do
			restore_conceal(win)
		end
	end
	states[buf] = nil
end

function M.attach(buf)
	buf = (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
	if not enabled or states[buf] or not api.nvim_buf_is_valid(buf) then
		return
	end
	if not vim.tbl_contains(cfg.filetypes, vim.bo[buf].filetype) then
		return
	end
	local st = {
		info = {},
		rendered = {},
		table_of = {},
		layouts = {},
		cache = {},
		cache_size = 0,
		icon_w = vim.fn.strdisplaywidth(cfg.link.icon),
		group = api.nvim_create_augroup("md_render_buf_" .. buf, { clear = true }),
	}
	st.layout_for = make_layout_for(buf, st)
	states[buf] = st

	local schedule_rescan
	schedule_rescan, st.cancel = util.debounce(cfg.debounce_ms, function()
		if states[buf] == st and api.nvim_buf_is_valid(buf) then
			rescan(buf, st)
			st.anti_row = nil
			render_visible(buf, st)
		end
	end)

	local au = function(events, fn)
		api.nvim_create_autocmd(events, { group = st.group, buffer = buf, callback = fn })
	end
	au({ "TextChanged", "TextChangedI" }, function()
		schedule_rescan()
	end)
	-- ModeChanged / OptionSet: whether the cursor line is raw depends on the mode and 'concealcursor'.
	au({ "CursorMoved", "CursorMovedI", "ModeChanged", "OptionSet" }, function(ev)
		if ev.event == "OptionSet" and ev.match ~= "concealcursor" then
			return
		end
		on_cursor(buf, st)
	end)
	au("BufWinEnter", function()
		set_conceal(api.nvim_get_current_win())
		render_visible(buf, st)
	end)
	au({ "BufWipeout", "BufDelete" }, function()
		M.detach(buf)
	end)
	au("FileType", function()
		if not vim.tbl_contains(cfg.filetypes, vim.bo[buf].filetype) then
			M.detach(buf)
		end
	end)

	for _, win in ipairs(windows_of(buf)) do
		set_conceal(win)
	end
	rescan(buf, st)
	render_visible(buf, st)
end

--- Render rows that became visible in scrolled windows.
local function on_scroll()
	for key in pairs(vim.v.event) do
		local win = tonumber(key)
		if win and api.nvim_win_is_valid(win) then
			local buf = api.nvim_win_get_buf(win)
			local st = states[buf]
			if st then
				render_win(buf, st, win)
			end
		end
	end
end

function M.enable()
	enabled = true
	for _, buf in ipairs(api.nvim_list_bufs()) do
		if api.nvim_buf_is_loaded(buf) then
			M.attach(buf)
		end
	end
end

function M.disable()
	enabled = false
	for buf in pairs(states) do
		M.detach(buf)
	end
end

function M.toggle()
	if enabled then
		M.disable()
	else
		M.enable()
	end
	vim.notify("md-render " .. (enabled and "enabled" or "disabled"))
end

function M.is_enabled()
	return enabled
end

--- Render visible rows of every window showing buf (tests / benchmarks).
function M._render_visible(buf)
	local st = states[buf]
	if st then
		render_visible(buf, st)
	end
end

--- Force an immediate rescan + render (tests / benchmarks).
function M._rescan(buf)
	local st = states[buf]
	if st then
		rescan(buf, st)
		st.anti_row = nil
		render_visible(buf, st)
	end
end

--- Buffer state (tests / diagnostics).
function M.state(buf)
	return states[(buf == nil or buf == 0) and api.nvim_get_current_buf() or buf]
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(require("md_render.config")), opts or {})
	enabled = cfg.enabled
	render.configure(cfg)
	require("md_render.commands").create()
	require("md_render.highlights").setup()
	api.nvim_clear_autocmds({ group = group })
	api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = cfg.filetypes,
		callback = function(ev)
			-- defer so the buffer is shown in its window first
			vim.schedule(function()
				M.attach(ev.buf)
			end)
		end,
	})
	api.nvim_create_autocmd("WinScrolled", { group = group, callback = on_scroll })
	api.nvim_create_autocmd("ColorScheme", {
		group = group,
		callback = function()
			require("md_render.highlights").setup()
		end,
	})
	if enabled then
		M.enable()
	end
end

return M

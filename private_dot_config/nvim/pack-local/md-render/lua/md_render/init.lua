-- md-render: fast markdown rendering (headings, checkboxes, lists, code blocks,
-- quotes/callouts, rules, links, aligned tables).
--
-- Architecture (see specs/performance.md):
--   * scan    : whole-buffer block scan (Rust or Lua) on attach; after edits only the
--               changed part is re-scanned (incremental.lua), 120 ms after the last one
--   * edits   : tracked with nvim_buf_attach (on_lines), so every change counts (undo,
--               popup menu, external tools) and a :w (no text change) changes nothing
--   * render  : only visible rows (+margin); newly exposed rows on WinScrolled
--   * tables  : spans found lazily, measured once per scan, cached by content
--   * cursor  : CursorMoved only re-renders the old and new cursor line
--   * ts      : markdown treesitter queries tuned for typing and opening (ts.lua)
local api = vim.api
local backend = require("md_render.backend")
local render = require("md_render.render")
local incremental = require("md_render.incremental")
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
	return vim.fn.win_findbuf(buf)
end

--- Rows render_win renders in `win`: the visible range plus the margin (0-based, inclusive).
local function visible_range(buf, win)
	local top = vim.fn.line("w0", win) - 1
	local bot = vim.fn.line("w$", win) - 1
	return math.max(0, top - cfg.margin), math.min(api.nvim_buf_line_count(buf) - 1, bot + cfg.margin)
end

--- Rows [s, e] of the table containing `row` (header, delimiter, body), or nil.
--- Found by walking the scan up and down, once per table per scan.
local function table_span(st, row)
	local span = st.spans[row]
	if span then
		return span
	end
	local info = st.info
	if info[row * 4 + 1] ~= K.TABLE then
		return nil
	end
	local s = row
	while info[s * 4 + 2] ~= 1 do -- walk up to the header row
		s = s - 1
		if s < 0 or info[s * 4 + 1] ~= K.TABLE then
			return nil
		end
	end
	local e = s + 1 -- delimiter row; body rows follow
	while info[(e + 1) * 4 + 1] == K.TABLE and info[(e + 1) * 4 + 2] == 0 do
		e = e + 1
	end
	span = { s, e }
	for r = s, e do
		st.spans[r] = span
	end
	return span
end

--- Where padding goes in a cell: right after its text (left/default alignment) or right
--- before it (right alignment), inside the cell's own spaces. 0-based byte columns.
local function text_bounds(line, cs, ce)
	local a, b = cs, ce
	while a < b and (line:byte(a + 1) == 32 or line:byte(a + 1) == 9) do
		a = a + 1
	end
	while b > a and (line:byte(b) == 32 or line:byte(b) == 9) do
		b = b - 1
	end
	if a == b then -- blank cell: after its first space
		a = math.min(cs + 1, ce)
		b = a
	end
	return a, b
end

--- Table layouts, computed lazily per scan and cached by content.
local function make_layout_for(buf, st)
	return function(row)
		local span = table_span(st, row)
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
				cell.ts, cell.te = text_bounds(rows[r + 1] or "", cell.cs, cell.ce)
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

--- Scan the whole buffer and drop every mark (attach, reload, large or odd edits).
local function full_rescan(buf, st)
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	st.info = backend.scan(lines)
	st.n = #lines
	st.dirty = nil
	st.spans, st.layouts, st.rendered = {}, {}, {}
	st.anti_row = nil
	st.stats.full = st.stats.full + 1
	api.nvim_buf_clear_namespace(buf, render.ns, 0, -1)
end

--- After incremental.apply re-classified rows [s, stop): drop their marks, carry the
--- `rendered` flags of the visible rows outside that range over to their new row numbers,
--- and make the cursor line render again (its anti-conceal state may have changed).
local function after_splice(buf, st, s, stop, delta)
	local n = st.n
	-- Deleting the last lines can leave marks of the deleted rows on the new last row.
	local cs = math.min(s, math.max(0, n - 1))
	api.nvim_buf_clear_namespace(buf, render.ns, cs, stop >= n and -1 or stop)
	local old, rendered = st.rendered, {}
	-- Only visible rows are carried over (O(visible)); rows elsewhere keep their (moved,
	-- still correct) marks and are simply rendered again when they come into view.
	for _, win in ipairs(windows_of(buf)) do
		local first, last = visible_range(buf, win)
		for row = first, last do
			local was = row < cs and row or (row >= stop and row - delta or nil)
			if was and old[was] then
				rendered[row] = true
			end
		end
	end
	local a = st.anti_row
	if a then
		local now = a < cs and a or (a >= stop - delta and a + delta or nil)
		if now then
			rendered[now] = nil
		end
		st.anti_row = nil
	end
	local win = api.nvim_get_current_win()
	if api.nvim_win_get_buf(win) == buf then
		rendered[api.nvim_win_get_cursor(win)[1] - 1] = nil
	end
	st.rendered = rendered
	st.spans, st.layouts = {}, {}
end

--- Bring the scan up to date with the buffer: incremental when possible.
local function update(buf, st)
	local d = st.dirty
	if not d then
		return
	end
	local ok, s, stop = false, nil, nil
	if type(d) == "table" then
		ok, s, stop = pcall(incremental.apply, buf, st, backend.scan)
		if not ok then
			st.stats.errors = st.stats.errors + 1
			s = nil
		end
	end
	if s then
		st.dirty = nil
		st.stats.incremental = st.stats.incremental + 1
		st.stats.last = { s, stop }
		after_splice(buf, st, s, stop, d.delta)
	else
		full_rescan(buf, st)
	end
end

local function render_win(buf, st, win)
	-- Lines moved since the last scan: wait for the debounced rescan.
	if st.dirty then
		return
	end
	local first, last = visible_range(buf, win)
	local cursor = api.nvim_win_get_cursor(win)[1] - 1
	local anti_ok = anti_enabled(win) and win == api.nvim_get_current_win()
	for row = first, last do
		if not st.rendered[row] then
			local anti = anti_ok and row == cursor
			local old = st.anti_row
			if anti and old and old ~= row and st.rendered[old] then
				-- the cursor moved before CursorMoved re-rendered the old raw line
				render.line(buf, st, old, false)
			end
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
	if st.dirty then
		return -- stale scan; the pending rescan re-renders the cursor line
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
	-- Forget the state first: the buffer callback sees it is gone and detaches itself
	-- on the next change (it only holds `buf` and a token, never the state).
	states[buf] = nil
	st.close() -- stop and close the debounce timer (an open uv timer keeps its callback alive)
	pcall(api.nvim_del_augroup_by_id, st.group)
	if api.nvim_buf_is_valid(buf) then
		pcall(api.nvim_buf_clear_namespace, buf, render.ns, 0, -1)
		for _, win in ipairs(windows_of(buf)) do
			pcall(restore_conceal, win)
		end
	end
end

function M.attach(buf)
	buf = (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
	if not enabled or states[buf] or not api.nvim_buf_is_loaded(buf) then
		return
	end
	if not vim.tbl_contains(cfg.filetypes, vim.bo[buf].filetype) then
		return
	end
	local token = {}
	local st = {
		token = token,
		info = {},
		n = 0,
		rendered = {},
		spans = {},
		layouts = {},
		cache = {},
		cache_size = 0,
		stats = { full = 0, incremental = 0, errors = 0 },
		icon_w = vim.fn.strdisplaywidth(cfg.link.icon),
	}

	-- Every change reaches on_lines (insert mode, popup menu, undo, :s, external tools,
	-- formatters); writing the file does not, so a :w never makes the scan look stale.
	-- The callbacks only capture `buf` and `token`, so a detached state can be collected.
	local attached = api.nvim_buf_attach(buf, false, {
		on_lines = function(_, _, _, first, last, new_last)
			local cur = states[buf]
			if not cur or cur.token ~= token then
				return true -- detached or replaced: stop calling us
			end
			incremental.mark(cur, first, last, new_last)
			cur.schedule_rescan()
		end,
		-- whole buffer replaced in place (e.g. :checktime reloading a changed file)
		on_reload = function()
			local cur = states[buf]
			if cur and cur.token == token then
				cur.dirty = "full"
				cur.schedule_rescan()
			end
		end,
		-- buffer unloaded (:bunload, :e!, wipe): forget it, so the FileType that follows a
		-- reload attaches again from scratch
		on_detach = function()
			local cur = states[buf]
			if cur and cur.token == token then
				M.detach(buf)
			end
		end,
	})
	if not attached then
		return
	end

	st.group = api.nvim_create_augroup("md_render_buf_" .. buf, { clear = true })
	st.layout_for = make_layout_for(buf, st)
	states[buf] = st

	st.schedule_rescan, st.cancel, st.close = util.debounce(cfg.debounce_ms, function()
		if states[buf] == st and api.nvim_buf_is_valid(buf) then
			update(buf, st)
			render_visible(buf, st)
		end
	end)

	local au = function(events, fn)
		api.nvim_create_autocmd(events, { group = st.group, buffer = buf, callback = fn })
	end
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
	full_rescan(buf, st)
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

--- Resized windows: re-render their visible rows (horizontal rules follow the width).
local function on_resize(wins)
	local seen = {}
	for _, win in ipairs(wins or {}) do
		if api.nvim_win_is_valid(win) then
			local buf = api.nvim_win_get_buf(win)
			local st = states[buf]
			if st and not seen[buf] then
				seen[buf] = true
				st.rendered, st.anti_row = {}, nil
				render_visible(buf, st)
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

--- Run a pending (debounced) update now, then render (tests / benchmarks).
function M._flush(buf)
	local st = states[buf]
	if st then
		st.cancel()
		update(buf, st)
		render_visible(buf, st)
	end
end

--- WinResized handler for the given windows (tests: the event does not fire under -l).
function M._resized(wins)
	on_resize(wins)
end

--- Force an immediate full rescan + render (tests / benchmarks).
function M._rescan(buf)
	local st = states[buf]
	if st then
		st.cancel()
		full_rescan(buf, st)
		render_visible(buf, st)
	end
end

--- Buffer state (tests / diagnostics).
function M.state(buf)
	return states[(buf == nil or buf == 0) and api.nvim_get_current_buf() or buf]
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(require("md_render.config")), opts or {})
	-- The padding character must take exactly one cell (alignment counts it as one).
	if type(cfg.table) ~= "table" then
		cfg.table = {}
	end
	local pc = cfg.table.pad_char
	if type(pc) ~= "string" or pc:find("%c") or vim.fn.strdisplaywidth(pc) ~= 1 then
		cfg.table.pad_char = "_"
	end
	enabled = cfg.enabled
	render.configure(cfg)
	require("md_render.commands").create()
	require("md_render.highlights").setup()
	-- Must run before the first markdown buffer starts treesitter (Neovim's markdown
	-- ftplugin does that on FileType, before any autocmd defined here).
	require("md_render.ts").setup()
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
	api.nvim_create_autocmd("WinResized", {
		group = group,
		callback = function()
			on_resize(vim.v.event.windows)
		end,
	})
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

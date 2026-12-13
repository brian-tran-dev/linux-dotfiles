-- A scrollbar for each file window (specs/index.md), drawn like VS Code's: its
-- overview ruler (marks for git changes, search matches, diagnostics and the cursor)
-- with the scrollbar slider on top. Visual only. A one-column float over the window's
-- last text column; a Kitty image where the terminal supports it, else block
-- characters.
local api = vim.api
local uv = vim.uv
local geometry = require("scrollbar.geometry")
local marks = require("scrollbar.marks")
local cells = require("scrollbar.cells")
local image = require("scrollbar.image")
local hl = require("scrollbar.highlights")

local M = {}

---@class ScrollbarConfig
local defaults = {
	enabled = true,
	--- "auto" (Kitty images when the terminal supports them), "kitty" or "cells"
	renderer = "auto",
	--- { w, h } cell size in pixels when the terminal reports none
	kitty_cell_px = nil,
	marks = { diagnostics = true, git = true, search = true, cursor = true },
	--- dashboards and the like (file windows of these filetypes get no bar)
	exclude_filetypes = { "alpha", "dashboard", "snacks_dashboard", "ministarter", "starter" },
	--- windows smaller than this get no bar
	min_height = 4,
	min_width = 12,
	--- image redraws per second at most (block characters redraw at once)
	max_fps = 30,
}
M.options = vim.deepcopy(defaults)

local EDIT_DEBOUNCE_MS = 120 -- edits: positions recounted once typing pauses
local SLOW_EDIT_DEBOUNCE_MS = 1000 -- ... once it pauses longer, for costly layouts
local SETTLE_MS = 300 -- after activity: re-check the total (folds, virtual lines)
local COSTLY_MS = 8 -- a layout pass slower than this is "costly" (huge or wrapped)

local ns = api.nvim_create_namespace("scrollbar")
local group
local enabled = false
local bars = {} -- target window -> bar
local floats = {} -- bar float window -> target window
local busy = false -- our own window option changes (OptionSet ignores them)
local layout_seq = 0
local excluded = {}

local function kitty()
	return require("pack_local.kitty")
end

----------------------------------------------------------------------------------------
-- Which windows get a bar
----------------------------------------------------------------------------------------

local function eligible(win)
	if not api.nvim_win_is_valid(win) or floats[win] then
		return false
	end
	local wv = vim.w[win].scrollbar
	if wv == false then
		return false
	end
	if api.nvim_win_get_config(win).relative ~= "" then
		return false
	end
	if wv == true then
		return true
	end
	local buf = api.nvim_win_get_buf(win)
	local bo = vim.bo[buf]
	if bo.buftype ~= "" and bo.buftype ~= "help" then
		return false
	end
	if excluded[bo.filetype] or vim.b[buf].scrollbar == false then
		return false
	end
	return true
end

----------------------------------------------------------------------------------------
-- The float
----------------------------------------------------------------------------------------

local function float_config(bar, info)
	return {
		relative = "win",
		win = bar.win,
		row = 0, -- relative="win" rows start below the winbar
		col = info.width - 1,
		width = 1,
		height = info.height,
		focusable = false,
		mouse = false,
		zindex = 10,
	}
end

local function set_rows(bar, rows)
	if bar.rows == rows then
		return
	end
	local lines = {}
	for i = 1, rows do
		lines[i] = " "
	end
	api.nvim_buf_set_lines(bar.fbuf, 0, -1, false, lines)
	api.nvim_buf_clear_namespace(bar.fbuf, ns, 0, -1)
	bar.rows, bar.text, bar.hls = rows, {}, {}
end

local function show(bar, info)
	if not (bar.fbuf and api.nvim_buf_is_valid(bar.fbuf)) then
		bar.fbuf = api.nvim_create_buf(false, true)
		vim.bo[bar.fbuf].bufhidden = "wipe"
		vim.bo[bar.fbuf].undolevels = -1
		bar.rows, bar.text, bar.hls = nil, {}, {}
	end
	local cfg = float_config(bar, info)
	set_rows(bar, info.height)
	if bar.fwin and api.nvim_win_is_valid(bar.fwin) then
		local key = cfg.row .. ":" .. cfg.col .. ":" .. cfg.height
		if bar.cfg_key ~= key then
			api.nvim_win_set_config(bar.fwin, cfg)
			bar.cfg_key = key
		end
		return
	end
	cfg.style, cfg.noautocmd = "minimal", true
	busy = true
	local ok, fwin = pcall(api.nvim_open_win, bar.fbuf, false, cfg)
	if ok then
		bar.fwin = fwin
		floats[fwin] = bar.win
		bar.cfg_key = cfg.row .. ":" .. cfg.col .. ":" .. cfg.height
		local wo = vim.wo[fwin]
		-- opaque, like VS Code's ruler; cell groups use blend = 0 too, so a global
		-- 'winblend' cannot fade them
		wo.winblend = 0
		wo.winhighlight = "Normal:ScrollbarFloat,NormalNC:ScrollbarFloat,NormalFloat:ScrollbarFloat,EndOfBuffer:ScrollbarFloat"
		wo.wrap = false
	end
	busy = false
end

local function drop_image(bar)
	local img = bar.img
	if not img then
		return
	end
	bar.img = nil
	kitty().delete(img.ids)
	for _, g in ipairs(img.groups) do
		pcall(api.nvim_set_hl, 0, g, {})
	end
end

local function hide(bar)
	if bar.fwin then
		floats[bar.fwin] = nil
		if api.nvim_win_is_valid(bar.fwin) then
			pcall(api.nvim_win_close, bar.fwin, true)
		end
		bar.fwin = nil
	end
	bar.rows, bar.frame_key = nil, nil
	if bar.img then
		bar.img.key = nil
	end
end

local function remove(bar)
	hide(bar)
	drop_image(bar)
	if bar.fbuf and api.nvim_buf_is_valid(bar.fbuf) then
		pcall(api.nvim_buf_delete, bar.fbuf, { force = true })
	end
	bars[bar.win] = nil
end

----------------------------------------------------------------------------------------
-- Measuring
----------------------------------------------------------------------------------------

local function ensure_marks(buf)
	local s = marks.get(buf)
	if not s.loaded then
		s.loaded = true
		local o = M.options.marks
		if o.diagnostics then
			marks.update_diagnostics(buf)
		end
		if o.git then
			marks.update_git(buf)
		end
	end
	return s
end

--- One pass over the buffer: total rows and checkpoints. Its cost is remembered:
--- costly layouts skip the idle re-check and wait for longer typing pauses.
local function relayout(bar, buf, key)
	layout_seq = layout_seq + 1
	local t0 = uv.hrtime()
	local n = api.nvim_buf_line_count(buf)
	local s = ensure_marks(buf)
	local cps, total, pos = geometry.measure(bar.win, n, marks.lines(s))
	bar.layout = { key = key, id = layout_seq, total = total, cps = cps, n = n, buf = buf, pos = pos, pos_version = s.version }
	bar.cost = (uv.hrtime() - t0) / 1e6
	bar.anchor, bar.marks_cache, bar.dirty = nil, nil, false
end

--- Marks in view rows ({ top, bottom, kind }, sorted by top) for the current layout
--- (cached until it or the marks change).
local function row_marks(bar, buf)
	local lay = bar.layout
	local s = ensure_marks(buf)
	if lay.pos_version ~= s.version then
		lay.pos = geometry.positions(bar.win, marks.lines(s), lay.cps, lay.n)
		lay.pos_version = s.version
		bar.marks_cache = nil
	end
	local key = lay.id .. ":" .. s.version
	if bar.marks_cache and bar.marks_cache.key == key then
		return bar.marks_cache.list, key
	end
	local pos, list = lay.pos, {}
	local o = M.options.marks
	if o.diagnostics then
		for _, d in ipairs(s.diag) do
			local p = pos[d[1]]
			if p then
				list[#list + 1] = { p, p + 1, d[2] }
			end
		end
	end
	if o.git then
		for _, g in ipairs(s.git) do
			local a, b = pos[g[1]], pos[g[2] + 1]
			if a then
				local kind = g[3]
				list[#list + 1] = { a, kind ~= "delete" and b or a + 1, kind }
			end
		end
	end
	if o.search then
		for _, l in ipairs(s.search) do
			local p = pos[l]
			if p then
				list[#list + 1] = { p, p + 1, "search" }
			end
		end
	end
	table.sort(list, function(x, y)
		return x[1] < y[1]
	end)
	bar.marks_cache = { key = key, list = list }
	return list, key
end

----------------------------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------------------------

local function draw_cells(bar, frame)
	local rows = frame.rows
	-- the slider to half a row: VS Code's maths with half rows for pixels, at least a row.
	-- Neovide paints the strip between the last column and its window's right edge
	-- with each row's last background; a half row (`▀` / `▄`) ends there half a row
	-- off, so the slider showed as two bars. On that edge it moves by whole rows.
	local st, size
	if frame.whole_rows then
		st, size = geometry.slider(rows, frame.scroll, frame.above, 1)
		if st then
			st, size = st * 2, size * 2
		end
	else
		st, size = geometry.slider(rows * 2, frame.scroll * 2, frame.above * 2, 2)
	end
	local slider = st and { st, st + size } or nil
	local f = rows / frame.scroll
	local cm = bar.cell_marks
	local ckey = frame.marks_key .. ":" .. rows .. ":" .. frame.scroll
	if not cm or cm.key ~= ckey then
		local list = {}
		for i, m in ipairs(frame.marks) do
			list[i] = { m[1] * f, m[2] * f, m[3] }
		end
		cm = { key = ckey, list = list }
		bar.cell_marks = cm
	end
	local cursor = frame.cursor and frame.cursor * f or nil
	local out = cells.layout(rows, slider, cm.list, cursor, hl.palette)
	local text, hls = bar.text, bar.hls
	local changed = false
	for r, c in ipairs(out) do
		if text[r] ~= c[1] then
			changed = true
			break
		end
	end
	if changed then
		local lines = {}
		for r, c in ipairs(out) do
			lines[r] = c[1]
			text[r] = c[1]
		end
		api.nvim_buf_set_lines(bar.fbuf, 0, -1, false, lines)
	end
	for r, c in ipairs(out) do
		local g = hl.cell_group(c[2], c[3])
		if hls[r] ~= g or changed then
			api.nvim_buf_set_extmark(bar.fbuf, ns, r - 1, 0, { id = r, end_col = #c[1], hl_group = g, strict = false })
			hls[r] = g
		end
	end
end

local placeholder_cache = {}
local function placeholders(rows)
	local p = placeholder_cache[rows]
	if not p then
		p = kitty().placeholder_lines(1, rows)
		placeholder_cache = { [rows] = p }
	end
	return p
end

--- Draw as a Kitty image; false when it cannot (the caller draws cells).
local function draw_image(bar, frame, force)
	local k = kitty()
	local rows = frame.rows
	if rows > k.MAX_CELLS then
		return false
	end
	local cell = k.cell_size(M.options.kitty_cell_px)
	local w, ch = cell.w, cell.h
	local h = rows * ch
	-- the cell is VS Code's 14-pixel scrollbar: its maths in its (CSS) pixels
	local dpr = w / image.SCROLLBAR_PX
	local row_css = ch / dpr
	local st, size = geometry.slider(rows * row_css, frame.scroll * row_css, frame.above * row_css, image.MIN_SLIDER_PX)
	local slider = st and { math.floor(st * dpr + 0.5), math.floor((st + size) * dpr + 0.5) } or nil
	local ratio = h / frame.scroll
	local key = table.concat({
		w,
		h,
		slider and slider[1] or "-",
		slider and slider[2] or "-",
		frame.marks_key,
		frame.scroll,
		frame.cursor and math.floor(frame.cursor * ratio) or "-",
		hl.key or "",
	}, ";")
	local img = bar.img
	if not img then
		img = { ids = { k.alloc_id(), k.alloc_id() }, groups = {}, cur = 2 }
		for i, id in ipairs(img.ids) do
			img.groups[i] = "ScrollbarImage" .. id
			api.nvim_set_hl(0, img.groups[i], { fg = k.id_color(id), blend = 0 })
		end
		bar.img = img
	end
	if not force and img.key == key then
		return true
	end
	local rgba = image.raster({
		w = w,
		h = h,
		dpr = dpr,
		ratio = ratio,
		marks = frame.marks,
		cursor = frame.cursor,
		slider = slider,
		palette = hl.palette,
	})
	-- two ids, alternating: the cells switch to the new image only once it is sent
	local nxt = img.cur % 2 + 1
	if not k.transmit(img.ids[nxt], rgba, w, h, 1, rows) then
		return false
	end
	img.cur, img.key = nxt, key
	local lines = placeholders(rows)
	api.nvim_buf_set_lines(bar.fbuf, 0, -1, false, lines)
	api.nvim_buf_clear_namespace(bar.fbuf, ns, 0, -1)
	for r = 1, rows do
		api.nvim_buf_set_extmark(bar.fbuf, ns, r - 1, 0, { end_col = #lines[r], hl_group = img.groups[nxt], strict = false })
	end
	bar.text, bar.hls = {}, {} -- the cell renderer starts over if it takes back
	return true
end

----------------------------------------------------------------------------------------
-- Rendering
----------------------------------------------------------------------------------------

local function renderer()
	local mode = kitty().resolve(M.options.renderer)
	if mode == "kitty" and image.available then
		return "kitty"
	end
	return "cells"
end

--- Bring a window's bar up to date. `force` redraws even when nothing seems changed.
local function render(win, force)
	local bar = bars[win]
	if not enabled or not eligible(win) then
		if bar then
			remove(bar)
		end
		return
	end
	if api.nvim_win_get_tabpage(win) ~= api.nvim_get_current_tabpage() then
		return -- drawn when its tab is entered
	end
	if not bar then
		bar = { win = win, text = {}, hls = {} }
		bars[win] = bar
	end
	local info = vim.fn.getwininfo(win)[1]
	local o = M.options
	if not info or info.height < o.min_height or info.width < o.min_width then
		return hide(bar)
	end
	local buf = api.nvim_win_get_buf(win)
	local textwidth = info.width - info.textoff
	local key = buf .. ":" .. textwidth
	if not bar.layout or bar.layout.key ~= key or bar.dirty then
		relayout(bar, buf, key)
	end
	local lay = bar.layout
	local view = api.nvim_win_call(win, vim.fn.winsaveview)
	local top = view.topline
	-- rows above the view: from the last top when near (scrolling), else from the
	-- checkpoint before it (jumps); never a count from the start of a big buffer
	local raw
	local a = bar.anchor
	if a and a.id == lay.id and math.abs(top - a.topline) < geometry.STEP then
		raw = a.raw + geometry.between(win, a.topline, top)
	else
		raw = geometry.from_checkpoint(win, lay.cps, top)
	end
	bar.anchor = { id = lay.id, topline = top, raw = raw }
	local above = raw + geometry.top_extra(win, view, textwidth)
	local rows = info.height
	bar.seen = { topline = top, botline = info.botline, lines = api.nvim_buf_line_count(buf), lnum = view.lnum }
	local list, marks_key = row_marks(bar, buf)
	local cursor = nil
	if o.marks.cursor then
		local lnum = math.max(view.lnum, top)
		cursor = raw + geometry.between(win, top, lnum)
		-- in a wrapped line: the screen row the cursor is on
		if vim.wo[win].wrap and view.col > 0 and textwidth > 0 then
			local vcol = api.nvim_win_call(win, function()
				return vim.fn.virtcol(".")
			end)
			if vcol > textwidth then
				local r = api.nvim_win_text_height(win, { start_row = lnum - 1, end_row = lnum - 1, start_vcol = 0, end_vcol = vcol })
				cursor = cursor + r.all - 1
			end
		end
	end
	local frame = {
		rows = rows,
		scroll = geometry.scroll_rows(lay.total, rows),
		above = above,
		marks = list,
		marks_key = marks_key,
		cursor = cursor,
		-- Neovide fills the sub-cell strip on the screen's right edge (draw_cells)
		whole_rows = vim.g.neovide and info.wincol + info.width - 1 >= vim.o.columns or false,
	}
	show(bar, info)
	if not bar.fwin then
		return
	end
	if renderer() == "kitty" and draw_image(bar, frame, force) then
		bar.mode = "kitty"
		return
	end
	if bar.img then
		drop_image(bar)
		bar.text, bar.hls = {}, {}
	end
	bar.mode = "cells"
	draw_cells(bar, frame)
end

----------------------------------------------------------------------------------------
-- Scheduling: block characters draw at once; images at most max_fps times a second
----------------------------------------------------------------------------------------

local pending = {} -- win -> force
local timer
local last_draw = 0
local settle_timer, edit_timer
local edited = {}

local function flush()
	local todo = pending
	pending = {}
	last_draw = uv.now()
	for win, force in pairs(todo) do
		local ok, err = pcall(render, win, force)
		if not ok and not tostring(err):find("E565") and not tostring(err):find("E11") then
			-- a bad state must not repeat on every keystroke: drop the bar
			if bars[win] then
				pcall(remove, bars[win])
			end
		end
	end
	if settle_timer then
		settle_timer:stop()
		settle_timer:start(SETTLE_MS, 0, vim.schedule_wrap(M._settle))
	end
end

--- Ask for a window's bar to be drawn (now, or when the frame budget allows).
function M.request(win, force)
	if not enabled then
		return
	end
	pending[win] = pending[win] or force or false
	local images = kitty().status() == "kitty" and M.options.renderer ~= "cells"
	local wait = images and (1000 / math.max(M.options.max_fps, 1)) - (uv.now() - last_draw) or 0
	if wait <= 0 then
		if timer then
			timer:stop()
		end
		flush()
	elseif timer and not timer:is_active() then
		timer:start(math.ceil(wait), 0, vim.schedule_wrap(flush))
	end
end

local function windows_of(buf)
	local out = {}
	for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
		if not floats[win] and api.nvim_win_get_buf(win) == buf then
			out[#out + 1] = win
		end
	end
	return out
end

local function request_buf(buf, force)
	for _, win in ipairs(windows_of(buf)) do
		M.request(win, force)
	end
end

local function request_tab(force, dirty)
	for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
		if not floats[win] then
			if dirty and bars[win] then
				bars[win].dirty = true
			end
			M.request(win, force)
		end
	end
end

--- After activity stops: re-count the total of each shown bar (folds opened or closed,
--- virtual lines added elsewhere); redraw those that changed.
function M._settle()
	for win, bar in pairs(bars) do
		if bar.fwin and bar.layout and api.nvim_win_is_valid(win) and (bar.cost or 0) < COSTLY_MS then
			if api.nvim_win_get_tabpage(win) == api.nvim_get_current_tabpage() then
				local total = api.nvim_win_text_height(win, {}).all
				if total ~= bar.layout.total then
					bar.dirty = true
					M.request(win)
				end
			end
		end
	end
end

local function search_check()
	if not M.options.marks.search then
		return
	end
	local seen = {}
	for win, bar in pairs(bars) do
		if bar.fwin and api.nvim_win_is_valid(win) then
			local buf = api.nvim_win_get_buf(win)
			if not seen[buf] then
				seen[buf] = true
				marks.update_search(buf, request_buf, true)
			end
		end
	end
end

--- Nothing pending: catch what no event reports (folds opened or closed in view, a new
--- search pattern, :nohlsearch).
local function on_safe_state()
	search_check()
	local win = api.nvim_get_current_win()
	local bar = bars[win]
	if not bar then
		if eligible(win) then
			M.request(win)
		end
		return
	end
	local seen = bar.seen
	if not seen or not bar.layout then
		return
	end
	local info = vim.fn.getwininfo(win)[1]
	if not info then
		return
	end
	local lines = api.nvim_buf_line_count(api.nvim_win_get_buf(win))
	if info.topline == seen.topline and lines == seen.lines and info.botline ~= seen.botline then
		bar.dirty = true -- same top, different bottom: folds or virtual lines in view
		M.request(win)
	end
end

----------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------

local function on_edit(buf)
	edited[buf] = true
	local wait = EDIT_DEBOUNCE_MS
	for _, win in ipairs(windows_of(buf)) do
		if bars[win] and (bars[win].cost or 0) >= COSTLY_MS then
			wait = SLOW_EDIT_DEBOUNCE_MS
		end
	end
	edit_timer:stop()
	edit_timer:start(
		wait,
		0,
		vim.schedule_wrap(function()
			local bufs = edited
			edited = {}
			for b in pairs(bufs) do
				if api.nvim_buf_is_valid(b) then
					if M.options.marks.search and marks._per_buf[b] then
						marks.update_search(b, request_buf)
					end
					for _, win in ipairs(windows_of(b)) do
						if bars[win] then
							bars[win].dirty = true
						end
						M.request(win)
					end
				end
			end
		end)
	)
end

local function install()
	group = api.nvim_create_augroup("pack_local_scrollbar", { clear = true })
	local au = function(ev, fn, opts)
		opts = opts or {}
		opts.group, opts.callback = group, fn
		api.nvim_create_autocmd(ev, opts)
	end
	au("WinScrolled", function()
		for k, _ in pairs(vim.v.event) do
			local win = tonumber(k)
			if win and bars[win] ~= nil or (win and not floats[win] and eligible(win)) then
				M.request(win)
			end
		end
	end)
	au("WinResized", function()
		for _, win in ipairs(vim.v.event.windows or {}) do
			if not floats[win] then
				M.request(win)
			end
		end
	end)
	au({ "CursorMoved", "CursorMovedI" }, function()
		local win = api.nvim_get_current_win()
		if bars[win] then
			M.request(win)
		end
	end)
	au({ "TextChanged", "TextChangedI", "TextChangedP" }, function(args)
		on_edit(args.buf)
	end)
	au({ "BufWinEnter", "WinEnter", "WinNew", "TabEnter", "FileType" }, function()
		vim.schedule(function()
			request_tab(false)
		end)
	end)
	au("OptionSet", function()
		if busy then
			return
		end
		local win = api.nvim_get_current_win()
		if vim.v.option_type == "global" then
			request_tab(false, true)
		elseif bars[win] or eligible(win) then
			if bars[win] then
				bars[win].dirty = true
			end
			M.request(win)
		end
	end)
	au("WinClosed", function(args)
		local win = tonumber(args.match)
		if not win then
			return
		end
		local target = floats[win]
		if target then
			-- our float closed by someone else (:only, :fclose): draw it again
			floats[win] = nil
			local bar = bars[target]
			if bar and bar.fwin == win then
				bar.fwin = nil
				bar.rows = nil
				vim.schedule(function()
					M.request(target, true)
				end)
			end
			return
		end
		local bar = bars[win]
		if bar then
			remove(bar)
		end
	end)
	au("DiagnosticChanged", function(args)
		if M.options.marks.diagnostics and marks._per_buf[args.buf] then
			marks.update_diagnostics(args.buf)
			request_buf(args.buf)
		end
	end)
	au("User", function(args)
		local buf = args.data and args.data.buffer
		if buf and M.options.marks.git and marks._per_buf[buf] then
			marks.update_git(buf)
			request_buf(buf)
		end
	end, { pattern = "GitSignsUpdate" })
	au("SafeState", on_safe_state)
	au("ColorScheme", function()
		hl.refresh()
		request_tab(true)
	end)
	au({ "VimResized", "FocusGained" }, function()
		if kitty().status() == "kitty" then
			kitty().remeasure()
		end
		request_tab(true, true)
	end)
	au({ "BufWipeout", "BufDelete" }, function(args)
		marks.forget(args.buf)
	end)
	au("VimLeavePre", function()
		for _, bar in pairs(bars) do
			pcall(drop_image, bar)
		end
	end)
end

local unsubscribe
local function listen(on)
	if unsubscribe then
		unsubscribe()
		unsubscribe = nil
	end
	if on then
		-- the renderer flips, or the cell size changed (re-read once a second while
		-- focused with images in use): redraw
		unsubscribe = kitty().on_change("scrollbar", function()
			request_tab(true)
		end)
	end
end

----------------------------------------------------------------------------------------
-- Public
----------------------------------------------------------------------------------------

function M.enable()
	if enabled then
		return
	end
	enabled = true
	hl.refresh()
	listen(true)
	kitty().resolve(M.options.renderer)
	request_tab(true)
end

function M.disable()
	enabled = false
	listen(false)
	for _, bar in pairs(bars) do
		remove(bar)
	end
	pending = {}
end

function M.toggle()
	if enabled then
		M.disable()
	else
		M.enable()
	end
end

function M.is_enabled()
	return enabled
end

--- One line for diagnosis: renderer and bars.
function M.status()
	local n = 0
	for _, bar in pairs(bars) do
		if bar.fwin then
			n = n + 1
		end
	end
	return ("scrollbar: %s, %d shown; %s"):format(
		enabled and "on" or "off",
		n,
		M.options.renderer == "cells" and "block characters (renderer = \"cells\")" or kitty().describe("images")
	)
end

---@param opts? ScrollbarConfig
function M.setup(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	excluded = {}
	for _, ft in ipairs(M.options.exclude_filetypes or {}) do
		excluded[ft] = true
	end
	timer = timer or uv.new_timer()
	settle_timer = settle_timer or uv.new_timer()
	edit_timer = edit_timer or uv.new_timer()
	install()
	if M.options.enabled then
		enabled = false
		M.enable()
	else
		M.disable()
	end
end

M._bars = bars
M._floats = floats
M._render = render
M._flush = function()
	if timer then
		timer:stop()
	end
	flush()
end

return M

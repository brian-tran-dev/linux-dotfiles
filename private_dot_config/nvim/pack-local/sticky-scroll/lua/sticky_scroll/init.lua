-- Sticky scroll (specs/index.md): VS Code's sticky scroll. The first lines of the
-- scopes the view is inside (functions, classes, headings, ...) stay at the top of the
-- window while you scroll through them, up to 5 lines and a quarter of the window.
-- Each sticky line is a one-row float showing the real buffer at that line, so it is
-- highlighted exactly as the text (treesitter, LSP, conceal, ...). Visual only, plus a
-- key to jump to one.
local api = vim.api
local model = require("sticky_scroll.model")
local state = require("sticky_scroll.state")

local M = {}

---@class StickyScrollConfig
local defaults = {
	enabled = true,
	--- VS Code's maxLineCount; also never more than a quarter of the window
	max_lines = 5,
	--- where scopes come from, first that has any (VS Code's order)
	models = { "outline", "folds", "indent" },
	--- file windows of these filetypes get no sticky lines
	exclude_filetypes = { "alpha", "dashboard", "snacks_dashboard", "ministarter", "starter" },
}
M.options = vim.deepcopy(defaults)

local ZINDEX = 9 -- over the text, under the scrollbar (10) and every other float (50)
local EDIT_DEBOUNCE_MS = 150
local HUGE = 1e9

local enabled = false
local group
local wins = {} ---@type table<integer, table> target window -> state
local floats = {} ---@type table<integer, integer> float -> target window
local excluded = { alpha = true, dashboard = true, snacks_dashboard = true, ministarter = true, starter = true }
local busy = false
local last_keys = "" -- the last two keys typed: zt and z<CR> are told from a scroll
local key_ns = api.nvim_create_namespace("pack_local_sticky_scroll_keys")
local edit_timer
local edited = {}

-- every group a float would draw with, mapped to the sticky ones
local function whl(text, nr)
	return table.concat({
		"Normal:" .. text,
		"NormalNC:" .. text,
		"NormalFloat:" .. text,
		"EndOfBuffer:" .. text,
		"FoldColumn:" .. text,
		"SignColumn:" .. text,
		"CursorLine:" .. text,
		"LineNr:" .. nr,
		"LineNrAbove:" .. nr,
		"LineNrBelow:" .. nr,
		"CursorLineNr:" .. nr,
	}, ",")
end
local WHL = whl("StickyScroll", "StickyScrollLineNumber")
local WHL_BOTTOM = whl("StickyScrollBottom", "StickyScrollLineNumberBottom")
local WHL_FOCUS = whl("StickyScrollFocus", "StickyScrollFocus")
local WHL_FOCUS_BOTTOM = whl("StickyScrollFocusBottom", "StickyScrollFocusBottom")

----------------------------------------------------------------------------------------
-- Colours (specs/rendering.md)
----------------------------------------------------------------------------------------

local function hl_refresh()
	api.nvim_set_hl(0, "StickyScroll", { link = "Normal", default = true })
	api.nvim_set_hl(0, "StickyScrollLineNumber", { link = "LineNr", default = true })
	api.nvim_set_hl(0, "StickyScrollFocus", { link = "CursorLine", default = true })
	-- VS Code's editorStickyScroll.shadow (scrollbar.shadow): #000000 dark, #dddddd light
	api.nvim_set_hl(0, "StickyScrollShadow", {
		fg = vim.o.background == "light" and "#dddddd" or "#000000",
		default = true,
	})
	local shadow = api.nvim_get_hl(0, { name = "StickyScrollShadow", link = false }).fg
	local function bottom(name, from)
		local a = api.nvim_get_hl(0, { name = from, link = false })
		a.underline, a.sp = true, shadow
		a.default = nil
		api.nvim_set_hl(0, name, a)
	end
	bottom("StickyScrollBottom", "StickyScroll")
	bottom("StickyScrollLineNumberBottom", "StickyScrollLineNumber")
	bottom("StickyScrollFocusBottom", "StickyScrollFocus")
end

----------------------------------------------------------------------------------------
-- Which windows
----------------------------------------------------------------------------------------

local function eligible(win)
	if not api.nvim_win_is_valid(win) or floats[win] then
		return false
	end
	local wv = vim.w[win].sticky_scroll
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
	return not (excluded[bo.filetype] or vim.b[buf].sticky_scroll == false)
end

----------------------------------------------------------------------------------------
-- Floats
----------------------------------------------------------------------------------------

local function close_float(st, i)
	local f = st.floats[i]
	st.floats[i], st.fs[i] = nil, nil
	if f then
		floats[f] = nil
		if api.nvim_win_is_valid(f) then
			busy = true
			pcall(api.nvim_win_close, f, true)
			busy = false
		end
	end
end

local function hide(st)
	for i = #st.floats, 1, -1 do
		close_float(st, i)
	end
	st.lines, st.n = {}, 0
end

local function remove(win)
	local st = wins[win]
	if st then
		hide(st)
		wins[win] = nil
	end
end

local function open_float(win, buf, row, width)
	busy = true
	local ok, f = pcall(api.nvim_open_win, buf, false, {
		relative = "win",
		win = win,
		row = row,
		col = 0,
		width = width,
		height = 1,
		focusable = false,
		mouse = false,
		zindex = ZINDEX,
		style = "minimal",
		noautocmd = true,
	})
	if ok then
		local wo = vim.wo[f]
		-- 'minimal' leaves these as the window it was opened from has them
		wo.foldenable = false
		wo.signcolumn = "no"
		wo.winbar = ""
		wo.wrap = false
		wo.winblend = 0
		wo.scrolloff = 0
		wo.sidescrolloff = 0
		wo.virtualedit = "all" -- the view may start past the end of a short line
		wo.concealcursor = "nvic" -- the float's cursor sits on its line: conceal it too
		wo.winhighlight = WHL
	end
	busy = false
	return ok and f or nil
end

local function show_line(f, line, leftcol)
	busy = true
	api.nvim_win_call(f, function()
		vim.fn.winrestview({ topline = line, topfill = 0, lnum = line, col = 0, leftcol = leftcol, skipcol = 0 })
		if leftcol > 0 then
			vim.fn.cursor(line, 1, leftcol)
		end
	end)
	busy = false
end

-- The gutter as wide as the window's: its line numbers (VS Code's sticky line numbers),
-- else blank.
local function gutter(win, info)
	local wo = vim.wo[win]
	return {
		textoff = info.textoff,
		num = wo.number or wo.relativenumber,
		rel = wo.relativenumber,
		conceal = wo.conceallevel,
		key = info.textoff .. ":" .. tostring(wo.number) .. tostring(wo.relativenumber) .. ":" .. wo.conceallevel,
	}
end

local function apply_gutter(f, g)
	local wo = vim.wo[f]
	busy = true
	local t = g.textoff
	if g.num and t >= 1 then
		wo.number = true
		wo.relativenumber = false
		wo.numberwidth = math.min(t, 20)
		wo.foldcolumn = t > 20 and tostring(math.min(t - 20, 9)) or "0"
	else
		wo.number = false
		wo.relativenumber = false
		wo.foldcolumn = tostring(math.min(t, 9))
	end
	wo.statuscolumn = ""
	wo.conceallevel = g.conceal
	busy = false
end

-- Relative numbers count from the window's cursor line (VS Code's relative mode).
local function rel_number(f, line, cur)
	busy = true
	vim.wo[f].statuscolumn = "%=" .. math.abs(line - cur) .. " "
	busy = false
end

local function draw(st, win, info, view, lines)
	local n = #lines
	local buf = info.bufnr
	for i = #st.floats, n + 1, -1 do
		close_float(st, i)
	end
	local leftcol = vim.wo[win].wrap and 0 or (view.leftcol or 0)
	local g = gutter(win, info)
	local cur = g.rel and api.nvim_win_get_cursor(win)[1] or nil
	local width = info.width
	for i = 1, n do
		local f, fs = st.floats[i], st.fs[i]
		if f and not (api.nvim_win_is_valid(f) and fs and fs.buf == buf) then
			close_float(st, i)
			f = nil
		end
		local row = (info.winbar or 0) + i - 1
		if not f then
			f = open_float(win, buf, row, width)
			if not f then
				break
			end
			floats[f] = win
			fs = { buf = buf, row = row, width = width }
			st.floats[i], st.fs[i] = f, fs
		elseif fs.row ~= row or fs.width ~= width then
			busy = true
			pcall(
				api.nvim_win_set_config,
				f,
				{ relative = "win", win = win, row = row, col = 0, width = width, height = 1 }
			)
			busy = false
			fs.row, fs.width = row, width
		end
		if fs.gkey ~= g.key then
			apply_gutter(f, g)
			fs.gkey, fs.rel = g.key, nil
		end
		if fs.line ~= lines[i] or fs.leftcol ~= leftcol then
			show_line(f, lines[i], leftcol)
			fs.line, fs.leftcol = lines[i], leftcol
		end
		if g.rel and g.num and fs.rel ~= math.abs(lines[i] - cur) then
			rel_number(f, lines[i], cur)
			fs.rel = math.abs(lines[i] - cur)
		end
		local h
		if st.focus == i then
			h = i == n and WHL_FOCUS_BOTTOM or WHL_FOCUS
		else
			h = i == n and WHL_BOTTOM or WHL
		end
		if fs.whl ~= h then
			busy = true
			vim.wo[f].winhighlight = h
			busy = false
			fs.whl = h
		end
	end
	st.lines, st.n = lines, #st.floats
end

----------------------------------------------------------------------------------------
-- Which lines (state.lua), measured in this window's screen rows
----------------------------------------------------------------------------------------

-- Runs inside nvim_win_call(win): foldclosed() is the current window's.
local function compute(win, info, view, max)
	local buf = info.bufnr
	local top = info.topline
	local nlines = api.nvim_buf_line_count(buf)
	local bot = math.min(info.botline + 1, nlines) -- the last line, even partly shown
	local root, name = model.get(buf, top, bot, M.options.models)
	if not root then
		return {}, nil
	end
	local cands = state.candidates(root, top, bot, nlines)
	if not cands[1] then
		return {}, name
	end
	local fc, fce = vim.fn.foldclosed, vim.fn.foldclosedend
	-- scopes hidden in a closed fold (VS Code's filterHiddenRanges)
	local kept = {}
	for _, c in ipairs(cands) do
		local f = fc(c.s)
		if not (f ~= -1 and f ~= c.s and c.e <= fce(c.s) + 1) then
			kept[#kept + 1] = c
		end
	end
	local th = api.nvim_win_text_height
	-- rows above the top that a count from the top line includes but the screen does
	-- not show: virtual lines above it scrolled away, its part scrolled off (smoothscroll)
	local fill_top = th(win, { start_row = top - 1, end_row = top - 1, end_vcol = 0 }).all
	local off = fill_top - (view.topfill or 0)
	if (view.skipcol or 0) > 0 then
		off = off + th(win, { start_row = top - 1, end_row = top - 1, end_vcol = view.skipcol }).all - fill_top
	end
	local function top_of(l)
		if l > bot then
			return HUGE
		end
		local f = fc(l)
		if f ~= -1 then
			l = f
		end
		if l < top then
			return -1
		end
		return th(win, { start_row = top - 1, end_row = l - 1, end_vcol = 0 }).all - off
	end
	local function bottom_of(l)
		if l > bot then
			return HUGE
		end
		local f = fce(l)
		if f ~= -1 then
			l = f
		end
		if l < top then
			return 0
		end
		return th(win, { start_row = top - 1, end_row = l - 1 }).all - off
	end
	return state.pick(kept, top_of, bottom_of, max), name
end

local function render(win)
	local st = wins[win]
	if not enabled or not eligible(win) then
		if st then
			remove(win)
		end
		return
	end
	if api.nvim_win_get_tabpage(win) ~= api.nvim_get_current_tabpage() then
		return -- drawn when its tab is entered
	end
	if not st then
		st = { floats = {}, fs = {}, lines = {}, n = 0 }
		wins[win] = st
	end
	local info = vim.fn.getwininfo(win)[1]
	if not info then
		return
	end
	local view = api.nvim_win_call(win, vim.fn.winsaveview)
	local max = math.min(M.options.max_lines, math.floor(info.height * 0.25 + 0.5))
	local lines, name = {}, nil
	if max >= 1 then
		api.nvim_win_call(win, function()
			lines, name = compute(win, info, view, max)
		end)
	end
	st.model = name
	st.top = info.topline
	draw(st, win, info, view, lines)
end

----------------------------------------------------------------------------------------
-- The cursor never stays under the sticky lines (specs/behavior.md "The cursor")
----------------------------------------------------------------------------------------

---@param moved_only? boolean the cursor moved without the view: skip the redraw
local function settle(win, moved_only)
	if not moved_only then
		render(win)
	end
	local st = wins[win]
	if not st or win ~= api.nvim_get_current_win() then
		return
	end
	local insert = api.nvim_get_mode().mode:find("^[iR]") ~= nil
	-- zt / z<CR>: the line asked for goes right below the sticky lines
	local to_top = last_keys == "zt" or last_keys == "z\r"
	last_keys = ""
	for _ = 1, 6 do
		local n = st.n
		if n == 0 then
			break
		end
		local row = api.nvim_win_call(win, vim.fn.winline) - 1
		if row >= n then
			break
		end
		local top = vim.fn.line("w0", win)
		local cur = api.nvim_win_get_cursor(win)[1]
		local last_top, last_cur = st.last_top, st.last_cur
		-- the view moved down without the cursor, dragging it along, or with it (wheel,
		-- CTRL-E, CTRL-D, neoscroll): the cursor moves below the sticky lines. Anything
		-- else (k, a jump, H, a click, zt) scrolls the view up just enough.
		local view_scroll = not to_top
			and last_top ~= nil
			and top > last_top
			and (cur == last_cur or (last_cur or 0) < top or cur - last_cur == top - last_top)
		busy = true
		api.nvim_win_call(win, function()
			if view_scroll and not insert and cur < api.nvim_buf_line_count(0) then
				vim.cmd("normal! " .. (n - row) .. "gj")
			else
				vim.cmd("normal! " .. (n - row) .. "\25")
			end
		end)
		busy = false
		render(win)
	end
	st.last_top = vim.fn.line("w0", win)
	st.last_cur = api.nvim_win_get_cursor(win)[1]
end

----------------------------------------------------------------------------------------
-- Scheduling
----------------------------------------------------------------------------------------

function M.request(win)
	if not enabled or busy or floats[win] then
		return
	end
	if win == api.nvim_get_current_win() then
		settle(win)
	else
		render(win)
	end
end

local function request_tab()
	for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
		if not floats[win] then
			M.request(win)
		end
	end
	-- windows of other tabs closed or no longer eligible
	for win in pairs(wins) do
		if not api.nvim_win_is_valid(win) then
			remove(win)
		end
	end
end

local function request_buf(buf)
	for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
		if not floats[win] and api.nvim_win_get_buf(win) == buf then
			M.request(win)
		end
	end
end

function M._on_symbols(buf)
	if enabled and api.nvim_buf_is_valid(buf) then
		request_buf(buf)
	end
end

local function on_edit(buf)
	edited[buf] = true
	edit_timer:stop()
	edit_timer:start(
		EDIT_DEBOUNCE_MS,
		0,
		vim.schedule_wrap(function()
			local bufs = edited
			edited = {}
			for b in pairs(bufs) do
				if api.nvim_buf_is_valid(b) then
					request_buf(b)
				end
			end
		end)
	)
end

-- aerial has no update event: chain onto its documented post_add_all_symbols hook.
-- Checked on every enable and BufWinEnter: aerial.setup() replaces its config keys.
local aerial_hook
local function hook_aerial()
	local cfg = package.loaded["aerial.config"]
	if type(cfg) ~= "table" or (aerial_hook and cfg.post_add_all_symbols == aerial_hook) then
		return
	end
	local prev = cfg.post_add_all_symbols
	aerial_hook = function(bufnr, items, ctx)
		if prev then
			items = prev(bufnr, items, ctx)
		end
		vim.schedule(function()
			M._on_symbols(bufnr)
		end)
		return items
	end
	cfg.post_add_all_symbols = aerial_hook
end

local function install()
	group = api.nvim_create_augroup("pack_local_sticky_scroll", { clear = true })
	local au = function(ev, fn, opts)
		opts = opts or {}
		opts.group, opts.callback = group, fn
		api.nvim_create_autocmd(ev, opts)
	end
	au("WinScrolled", function()
		for k in pairs(vim.v.event) do
			local win = tonumber(k)
			if win and not floats[win] and (wins[win] or eligible(win)) then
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
		local st = wins[win]
		if st and not busy then
			-- the sticky lines follow the view only: a move that did not scroll just
			-- checks the cursor (relative numbers follow it too)
			local scrolled = st.top ~= vim.fn.line("w0", win)
			settle(win, not scrolled and not vim.wo[win].relativenumber)
		end
	end)
	au({ "TextChanged", "TextChangedI" }, function(args)
		on_edit(args.buf)
	end)
	au({ "BufWinEnter", "WinEnter", "WinNew", "TabEnter", "FileType", "VimResized" }, function()
		hook_aerial()
		vim.schedule(request_tab)
	end)
	au("OptionSet", function()
		if busy then
			return
		end
		vim.schedule(request_tab)
	end)
	-- folds opened or closed in view (no scroll event): the view's last line moves
	au("SafeState", function()
		local win = api.nvim_get_current_win()
		local st = wins[win]
		if st and st.top then
			local key = vim.fn.line("w0", win) .. ":" .. vim.fn.line("w$", win)
			if st.safe_key ~= key then
				st.safe_key = key
				M.request(win)
			end
		end
	end)
	au("WinClosed", function(args)
		local win = tonumber(args.match)
		if not win then
			return
		end
		local target = floats[win]
		if target then
			-- one of ours closed by someone else (:only, :fclose): drawn again
			floats[win] = nil
			local st = wins[target]
			if st then
				for i, f in pairs(st.floats) do
					if f == win then
						st.floats[i], st.fs[i] = nil, nil
					end
				end
				-- keep the list dense
				local fl, fs = {}, {}
				for i = 1, 10 do
					if st.floats[i] then
						fl[#fl + 1], fs[#fs + 1] = st.floats[i], st.fs[i]
					end
				end
				st.floats, st.fs = fl, fs
				vim.schedule(function()
					M.request(target)
				end)
			end
			return
		end
		-- a float must never outlive its window (Neovim 0.12 crashes drawing one)
		remove(win)
	end)
	au("ColorScheme", function()
		hl_refresh()
		request_tab()
	end)
	au({ "BufWipeout", "BufDelete" }, function(args)
		model.forget(args.buf)
	end)
end

----------------------------------------------------------------------------------------
-- Jump to a sticky line (VS Code's Focus Sticky Scroll, keyboard only)
----------------------------------------------------------------------------------------

--- Pick a sticky line of the current window: starts on the last one; k/j (or the
--- arrows) move, Enter jumps to it, Esc (or q) leaves.
function M.focus()
	local win = api.nvim_get_current_win()
	local st = wins[win]
	if not st or st.n == 0 then
		return
	end
	local up, down = vim.keycode("<Up>"), vim.keycode("<Down>")
	local i = st.n
	local target
	while true do
		st.focus = i
		render(win)
		vim.cmd.redraw()
		local ok, key = pcall(vim.fn.getcharstr)
		if not ok then
			break
		end
		if key == "k" or key == up then
			i = math.max(1, i - 1)
		elseif key == "j" or key == down then
			i = math.min(st.n, i + 1)
		elseif key == "\r" or key == "\n" then
			target = st.lines[i]
			break
		else
			break
		end
		if st.n == 0 then
			break
		end
		i = math.min(i, st.n)
	end
	st.focus = nil
	render(win)
	if target then
		vim.cmd("normal! m'")
		api.nvim_win_set_cursor(win, { target, 0 })
		vim.cmd("normal! ^")
		settle(win)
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
	edit_timer = edit_timer or vim.uv.new_timer()
	vim.on_key(function(key)
		if not busy then
			last_keys = (last_keys .. key):sub(-2)
		end
	end, key_ns)
	hl_refresh()
	hook_aerial()
	install()
	request_tab()
end

function M.disable()
	enabled = false
	vim.on_key(nil, key_ns)
	if group then
		pcall(api.nvim_del_augroup_by_id, group)
		group = nil
	end
	for win in pairs(wins) do
		remove(win)
	end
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

function M.info()
	local win = api.nvim_get_current_win()
	local st = wins[win]
	local lines = {
		("sticky scroll: %s"):format(enabled and "on" or "off"),
	}
	if st then
		lines[#lines + 1] = ("this window: %d line(s) shown%s, scopes from %s"):format(
			st.n,
			st.n > 0 and (" (" .. table.concat(st.lines, ", ") .. ")") or "",
			st.model or "nothing (no outline, folds or indentation)"
		)
	elseif enabled then
		lines[#lines + 1] = "this window: not shown (not a file window, or excluded)"
	end
	return table.concat(lines, "\n")
end

function M.setup(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	excluded = {}
	for _, ft in ipairs(M.options.exclude_filetypes) do
		excluded[ft] = true
	end
	if M.options.enabled then
		M.enable()
	end
end

-- for tests
M._wins = wins
M._floats = floats
M._render = render
M._settle = settle

return M

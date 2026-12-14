-- Sticky scroll (specs/index.md): VS Code's sticky scroll. The first lines of the
-- scopes the view is inside (functions, classes, headings, ...) stay at the top of the
-- window while you scroll through them, up to 5 lines and a quarter of the window.
-- Each sticky line is a one-row float showing the real buffer at that line, so it is
-- highlighted exactly as the text (treesitter, LSP, conceal, ...). A click or a key
-- jumps to one (specs/behavior.md "Mouse", "Jump to a sticky line").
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
	--- an icon for each line's kind (function, class, heading, ...) before its text
	icons = true,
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
local pressed = false -- a press on a sticky line: its drag and release are swallowed too
local last_click -- { row, col, time } of that press: its double clicks are swallowed
local hovered -- { win, i }: the sticky line under the mouse ('mousemoveevent')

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
local WHL_HOVER = whl("StickyScrollHover", "StickyScrollLineNumber")

-- `w:sticky_scroll_plain`: groups drawn without their colours on the window's sticky
-- lines (diff-view's diff colours), mapped to an empty group
local function plain_whl(win)
	local groups = vim.w[win].sticky_scroll_plain
	if type(groups) ~= "table" then
		return ""
	end
	local out = {}
	for _, g in ipairs(groups) do
		if type(g) == "string" and g:match("^[%w_.@-]+$") then
			out[#out + 1] = "," .. g .. ":StickyScrollPlain"
		end
	end
	return table.concat(out)
end

-- the one under the mouse, else plain
local function whl_for(st, i)
	return (st.hover == i and WHL_HOVER or WHL) .. (st.plain or "")
end

----------------------------------------------------------------------------------------
-- Colours (specs/rendering.md)
----------------------------------------------------------------------------------------

-- An icon's group: the colour of its kind (aerial's, else StickyScrollIcon's) on the
-- icons' background. A highlight group has no "this one's colour on that one's
-- background", so one is made for each colour used, and made again with the colours.
local badges = {} ---@type table<string, string> colour group -> its group on the background
local BADGE_PAD = 1 -- a space each side of an icon, on its background too

local function badge_define(src, name)
	local f = api.nvim_get_hl(0, { name = src, link = false })
	local b = api.nvim_get_hl(0, { name = "StickyScrollIconBackground", link = false })
	api.nvim_set_hl(0, name, {
		fg = f.fg,
		ctermfg = f.ctermfg,
		bold = f.bold,
		italic = f.italic,
		bg = b.bg,
		ctermbg = b.ctermbg,
	})
end

local function badge(src)
	local name = badges[src]
	if not name then
		-- AerialFunctionIcon -> StickyScrollIconFunction; StickyScrollIcon -> ...IconOther
		name = "StickyScrollIcon" .. (src:match("^Aerial(%w+)Icon$") or "Other")
		badges[src] = name
		badge_define(src, name)
	end
	return name
end

local function badges_refresh()
	for src, name in pairs(badges) do
		badge_define(src, name)
	end
end

local function hl_refresh()
	-- the editor's background (VS Code's editorStickyScroll.background), with no shadow
	-- under the last line; a line's own highlights (diff colours) show as in the window
	api.nvim_set_hl(0, "StickyScroll", { link = "Normal", default = true })
	api.nvim_set_hl(0, "StickyScrollLineNumber", { link = "LineNr", default = true })
	-- VS Code's editorStickyScrollHover; CursorLine here
	api.nvim_set_hl(0, "StickyScrollHover", { link = "CursorLine", default = true })
	-- icons of kinds aerial has no colour for, and of plain blocks
	api.nvim_set_hl(0, "StickyScrollIcon", { link = "Comment", default = true })
	-- empty: what `w:sticky_scroll_plain` groups are drawn with
	api.nvim_set_hl(0, "StickyScrollPlain", {})
	-- the icons' own background: only the icon stands apart from the line
	api.nvim_set_hl(0, "StickyScrollIconBackground", { link = "NormalFloat", default = true })
	badges_refresh()
end

----------------------------------------------------------------------------------------
-- Icons: each line's kind as the breadcrumb shows it (aerial's icons and colours)
----------------------------------------------------------------------------------------

-- VS Code's codicons, as aerial gives them here (through lspkind); used without aerial
local ICONS = {
	Function = "\u{eabe}",
	Method = "\u{ea8c}",
	Constructor = "\u{eaf8}",
	Class = "\u{eb5b}",
	Struct = "\u{ea91}",
	Interface = "\u{eb61}",
	Enum = "\u{ea95}",
	Module = "\u{ea8b}",
	Namespace = "\u{ea8b}",
	Package = "\u{eb29}",
	Object = "\u{eabc}",
	Array = "\u{ea8a}",
	Keyword = "\u{eb62}",
}
local OTHER = "\u{eb63}" -- codicon symbol-misc: a scope of no known kind

---@param kind string|false
---@return string icon, string group
local function icon_for(buf, kind)
	if not kind then
		return OTHER, "StickyScrollIcon"
	end
	-- aerial's config loads on its first use: until then, the same icons from here
	local cfg = package.loaded["aerial.config"]
	local icon
	if cfg and cfg.icons and cfg.get_icon then
		local ok, got = pcall(cfg.get_icon, buf, kind, false)
		icon = ok and type(got) == "string" and vim.trim(got) or nil
	end
	if not icon or icon == "" then
		icon = ICONS[kind] or OTHER
	end
	local grp = "Aerial" .. kind .. "Icon"
	if vim.fn.hlexists(grp) == 0 then
		grp = "StickyScrollIcon"
	end
	return icon, grp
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

-- Other plugins drawing window-scoped decorations (diff-view) add the floats to their
-- namespaces: the event says which window's floats changed, M.floats(win) lists them.
local function announce(win)
	pcall(api.nvim_exec_autocmds, "User", { pattern = "StickyScrollFloats", data = { win = win }, modeline = false })
end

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
		local had = st.floats[1] ~= nil
		hide(st)
		wins[win] = nil
		if hovered and hovered.win == win then
			hovered = nil
		end
		if had then
			announce(win)
		end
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
	local stc = wo.statuscolumn
	return {
		textoff = info.textoff,
		num = wo.number or wo.relativenumber,
		rel = wo.relativenumber,
		stc = stc ~= "" and stc or nil,
		conceal = wo.conceallevel,
		icons = M.options.icons,
	}
end

local function esc(text)
	return (text:gsub("%%", "%%%%"))
end

-- A window with its own 'statuscolumn' (diff-view's single view: old and new numbers):
-- what it shows for `line`, as fixed text with its highlights for the float's.
local function stc_text(win, g, line)
	local ok, r = pcall(api.nvim_eval_statusline, g.stc, { winid = win, use_statuscol_lnum = line, highlights = true })
	if not ok or type(r) ~= "table" then
		return string.rep(" ", g.textoff)
	end
	local str, hls = r.str or "", r.highlights or {}
	local out = {}
	local first = hls[1] and hls[1].start or #str
	if first > 0 then
		out[#out + 1] = esc(str:sub(1, first))
	end
	for k, h in ipairs(hls) do
		local stop = hls[k + 1] and hls[k + 1].start or #str
		local grp = h.group and h.group ~= "" and ("%#" .. h.group .. "#") or "%*"
		out[#out + 1] = grp .. esc(str:sub(h.start + 1, stop))
	end
	out[#out + 1] = "%*" .. string.rep(" ", math.max(0, g.textoff - (r.width or 0)))
	return table.concat(out)
end

-- The float's column before the text, as fixed text: the window's gutter for `line`
-- (its 'statuscolumn', its number right-aligned as Neovim draws it, or blank), then
-- `icon` ({ text, group }) padded to `iw` cells.
local function gutter_text(win, g, line, cur, icon, iw)
	local t = g.textoff
	local out
	if g.stc then
		out = stc_text(win, g, line)
	elseif g.num and t >= 1 then
		-- relative numbers count from the window's cursor line (VS Code's relative mode)
		local n = tostring(g.rel and cur and math.abs(line - cur) or line)
		out = "%#StickyScrollLineNumber#" .. string.rep(" ", math.max(0, t - 1 - #n)) .. n .. " "
	else
		out = string.rep(" ", t)
	end
	if icon then
		-- the icon on its background, padded to the widest, then a space
		local pad = string.rep(" ", BADGE_PAD)
		out = out
			.. "%#"
			.. badge(icon[2])
			.. "#"
			.. pad
			.. esc(icon[1])
			.. string.rep(" ", iw - icon[3] - 2 * BADGE_PAD - 1)
			.. pad
			.. "%* "
	end
	return out
end

-- a new 'winhighlight' is not drawn until the window is (hover, w:sticky_scroll_plain)
local function set_whl(f, h)
	busy = true
	vim.wo[f].winhighlight = h
	busy = false
	pcall(api.nvim__redraw, { win = f, valid = false })
end

local function apply_gutter(f, g)
	local wo = vim.wo[f]
	busy = true
	-- the whole column is the float's 'statuscolumn' (drawn with numbers off too, as
	-- wide as its text)
	wo.number = false
	wo.relativenumber = false
	wo.foldcolumn = "0"
	wo.conceallevel = g.conceal
	busy = false
end

local function draw(st, win, info, view, lines, kinds)
	local before = table.concat(st.floats, ",")
	local n = #lines
	local buf = info.bufnr
	for i = #st.floats, n + 1, -1 do
		close_float(st, i)
	end
	local leftcol = vim.wo[win].wrap and 0 or (view.leftcol or 0)
	local g = gutter(win, info)
	local cur = g.rel and api.nvim_win_get_cursor(win)[1] or nil
	local width = info.width
	st.plain = plain_whl(win)
	-- icons: one column for all, as wide as the widest (on their background) and a
	-- space, so the texts line up
	local icons, iw = {}, 0
	if g.icons then
		for i = 1, n do
			local text, grp = icon_for(buf, kinds and kinds[i] or false)
			local w = vim.fn.strdisplaywidth(text)
			icons[i] = { text, grp, w }
			iw = math.max(iw, w + 2 * BADGE_PAD + 1)
		end
	end
	for i = 1, n do
		local f, fs = st.floats[i], st.fs[i]
		if f and not (api.nvim_win_is_valid(f) and fs and fs.buf == buf) then
			close_float(st, i)
			f = nil
		end
		local row = i - 1 -- relative="win" rows start below the winbar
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
		if fs.conceal ~= g.conceal then
			apply_gutter(f, g)
			fs.conceal = g.conceal
		end
		if fs.line ~= lines[i] or fs.leftcol ~= leftcol then
			show_line(f, lines[i], leftcol)
			fs.line, fs.leftcol = lines[i], leftcol
		end
		local text = gutter_text(win, g, lines[i], cur, icons[i], iw)
		if fs.stc ~= text then
			busy = true
			vim.wo[f].statuscolumn = text
			busy = false
			fs.stc = text
		end
		local h = whl_for(st, i)
		if fs.whl ~= h then
			set_whl(f, h)
			fs.whl = h
		end
	end
	st.lines, st.n = lines, #st.floats
	-- where they are on the screen, for clicks
	st.geo = {
		row = info.winrow + (info.winbar or 0),
		col = info.wincol,
		width = width,
		-- where the text starts in the floats
		textoff = info.textoff + iw,
	}
	if table.concat(st.floats, ",") ~= before then
		announce(win)
	end
end

local function refresh_whl(st)
	for i, f in ipairs(st.floats) do
		local fs = st.fs[i]
		local h = whl_for(st, i)
		if fs and fs.whl ~= h and api.nvim_win_is_valid(f) then
			set_whl(f, h)
			fs.whl = h
		end
	end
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
	-- a window can ask for its own order (diff-view: both sides of a diff alike)
	local order = vim.w[win].sticky_scroll_models
	if type(order) ~= "table" then
		order = M.options.models
	end
	local root, name = model.get(buf, top, bot, order)
	if not root then
		return {}, {}, nil
	end
	local cands = state.candidates(root, top, bot, nlines)
	if not cands[1] then
		return {}, {}, name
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
	local lines, ends, kinds = state.pick(kept, top_of, bottom_of, max)
	return lines, ends, kinds, name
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
		st = { floats = {}, fs = {}, lines = {}, ends = {}, n = 0 }
		wins[win] = st
	end
	local info = vim.fn.getwininfo(win)[1]
	if not info then
		return
	end
	local view = api.nvim_win_call(win, vim.fn.winsaveview)
	local max = math.min(M.options.max_lines, math.floor(info.height * 0.25 + 0.5))
	local lines, ends, kinds, name = {}, {}, {}, nil
	if max >= 1 then
		api.nvim_win_call(win, function()
			lines, ends, kinds, name = compute(win, info, view, max)
		end)
	end
	st.model = name
	st.ends, st.kinds = ends, kinds
	st.top = info.topline
	draw(st, win, info, view, lines, kinds)
end

----------------------------------------------------------------------------------------
-- The cursor never stays under the sticky lines (specs/behavior.md "The cursor")
----------------------------------------------------------------------------------------

---@param moved_only? boolean the cursor moved without the view: skip the redraw
---@param to_top? boolean as after zt: the cursor line right below the sticky lines
local function settle(win, moved_only, to_top)
	if not moved_only then
		render(win)
	end
	local st = wins[win]
	if not st or win ~= api.nvim_get_current_win() then
		return
	end
	local insert = api.nvim_get_mode().mode:find("^[iR]") ~= nil
	-- zt / z<CR>: the line asked for goes right below the sticky lines
	to_top = to_top or last_keys == "zt" or last_keys == "z\r"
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
		-- again once every ColorScheme handler has set its colours (the icons' background)
		vim.schedule(badges_refresh)
		request_tab()
	end)
	au({ "BufWipeout", "BufDelete" }, function(args)
		model.forget(args.buf)
	end)
end

----------------------------------------------------------------------------------------
-- Jump to a sticky line: the keyboard (VS Code's Focus Sticky Scroll) and the mouse
----------------------------------------------------------------------------------------

local function first_nonblank(buf, line)
	local text = api.nvim_buf_get_lines(buf, line - 1, line, false)[1] or ""
	return math.max(0, (text:find("%S") or 1) - 1)
end

--- Put the cursor on `line` of `win` (a jumplist entry first), at byte `col` (0-based),
--- else on its first non-blank, then bring it out from under the sticky lines. A line
--- above the view comes in right below them (VS Code reveals it with the least scroll;
--- Neovim would centre a far one).
local function jump(win, line, col)
	if not api.nvim_win_is_valid(win) then
		return
	end
	if api.nvim_get_mode().mode:find("^[vVsS\22\19]") then
		vim.cmd("normal! \27") -- a click ends Visual mode, as on the text
	end
	if api.nvim_get_current_win() ~= win then
		api.nvim_set_current_win(win)
	end
	local buf = api.nvim_win_get_buf(win)
	line = math.max(1, math.min(line, api.nvim_buf_line_count(buf)))
	local above = line < vim.fn.line("w0", win)
	vim.cmd("normal! m'")
	api.nvim_win_set_cursor(win, { line, col or first_nonblank(buf, line) })
	if above then
		vim.cmd("normal! zt")
	end
	settle(win, false, above)
end

--- Go to a sticky line of the current window: none, nothing; one, there at once;
--- several, a picker (vim.ui.select) lists them as the header shows them.
function M.focus()
	local win = api.nvim_get_current_win()
	local st = wins[win]
	local lines = st and vim.list_slice(st.lines, 1, st.n) or {}
	if #lines == 0 then
		return
	elseif #lines == 1 then
		return jump(win, lines[1])
	end
	local buf = api.nvim_win_get_buf(win)
	local w = #tostring(lines[#lines])
	local items = {}
	for i, l in ipairs(lines) do
		local text = vim.trim(api.nvim_buf_get_lines(buf, l - 1, l, false)[1] or "")
		local icon = M.options.icons and (icon_for(buf, st.kinds and st.kinds[i] or false) .. " ") or ""
		items[i] = { line = l, text = ("%" .. w .. "d  %s%s%s"):format(l, string.rep("  ", i - 1), icon, text) }
	end
	vim.ui.select(items, {
		prompt = "Sticky header",
		kind = "sticky_scroll",
		format_item = function(item)
			return item.text
		end,
	}, function(item)
		if item and api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then
			jump(win, item.line)
		end
	end)
end

-- The sticky line under the mouse (getmousepos()): its window, state and index.
-- Floats over it (hover, completion, a mouse-enabled float) take the click instead.
local function hit(p)
	local win = p and p.winid
	local st = win and wins[win]
	if not st or st.n == 0 or not st.geo then
		return
	end
	local g = st.geo
	local i = p.screenrow - g.row + 1
	if i < 1 or i > st.n or p.screencol < g.col or p.screencol >= g.col + g.width then
		return
	end
	return win, st, i
end

-- The byte (0-based) under the mouse on sticky line i, nil on the gutter
local function click_col(st, i, p)
	local x = p.screencol - st.geo.col - st.geo.textoff
	local f, fs = st.floats[i], st.fs[i]
	if x < 0 or not (f and fs and api.nvim_win_is_valid(f)) then
		return nil
	end
	local b = vim.fn.virtcol2col(f, st.lines[i], x + 1 + (fs.leftcol or 0))
	return math.max(0, b - 1)
end

local function set_hover(win, i)
	if hovered and (hovered.win ~= win or hovered.i ~= i) then
		local st = wins[hovered.win]
		hovered = nil
		if st then
			st.hover = nil
			refresh_whl(st)
		end
	end
	if win and not hovered then
		local st = wins[win]
		hovered = { win = win, i = i }
		st.hover = i
		refresh_whl(st)
	end
end

local BUTTONS = { LeftMouse = true, RightMouse = true, MiddleMouse = true, X1Mouse = true, X2Mouse = true }

--- A mouse key (keytrans form, e.g. "<C-LeftMouse>"): "" swallows it (vim.on_key).
--- VS Code's sticky lines: a click goes to the clicked place (on the line number: the
--- line), Shift+click to the scope's end, Ctrl+click to the definition under it. Other
--- buttons and double clicks do nothing there (they would act on the text hidden under
--- the line). The wheel and everything off the sticky lines go on as usual.
local function on_mouse(t)
	local name = t:match("(%w+)>$")
	if not name then
		return
	end
	if name == "MouseMove" then
		local win, _, i = hit(vim.fn.getmousepos())
		set_hover(win, i)
		return
	end
	if name:find("Drag$") or name:find("Release$") then
		if pressed then
			if name:find("Release$") then
				pressed = false
			end
			return ""
		end
		return
	end
	if not BUTTONS[name] then
		return
	end
	local prefix = t:sub(2, #t - #name - 1)
	local p = vim.fn.getmousepos()
	local now = vim.uv.now()
	if
		prefix:find("[234]%-")
		and last_click
		and last_click.row == p.screenrow
		and last_click.col == p.screencol
		and now - last_click.time <= vim.o.mousetime
	then
		pressed = true
		return "" -- the rest of a double click on a sticky line
	end
	local win, st, i = hit(p)
	if not win then
		pressed = false
		return
	end
	pressed = true
	last_click = { row = p.screenrow, col = p.screencol, time = now }
	if name ~= "LeftMouse" or prefix:find("[234AMD]%-") then
		return ""
	end
	local line, last = st.lines[i], st.ends[i]
	local col = click_col(st, i, p)
	local ctrl, shift = prefix:find("C%-") ~= nil, prefix:find("S%-") ~= nil
	vim.schedule(function()
		if shift and not ctrl then
			-- VS Code: the scope's end, centred when it is out of view
			local shown = last >= vim.fn.line("w0", win) and last <= vim.fn.line("w$", win)
			jump(win, last)
			if not shown and api.nvim_win_is_valid(win) then
				api.nvim_win_call(win, function()
					vim.cmd("normal! zz")
				end)
				settle(win)
			end
		else
			jump(win, line, col)
			if ctrl then
				-- the definition of what was clicked: <C-]> (LSP through 'tagfunc')
				local ok, err = pcall(vim.cmd, "normal! \29")
				if not ok then
					-- just "E426: Tag not found: x", as Neovim's own Ctrl+click says it
					err = tostring(err)
					vim.notify(err:match("(E%d+:.*)$") or err, vim.log.levels.ERROR)
				end
			end
		end
	end)
	return ""
end

local function on_key(key)
	if busy then
		return
	end
	last_keys = (last_keys .. key):sub(-2)
	if key:byte(1) ~= 0x80 then
		return
	end
	local mode = api.nvim_get_mode().mode
	if not (mode == "n" or mode:find("^[iRvVsS\22\19]")) then
		return -- operator pending, command line, prompts: as usual
	end
	return on_mouse(vim.fn.keytrans(key))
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
	vim.on_key(on_key, key_ns)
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

--- The sticky-line floats of `win` (for window-scoped decorations: see the
--- `User StickyScrollFloats` event).
---@return integer[]
function M.floats(win)
	local out = {}
	local st = wins[(win == nil or win == 0) and api.nvim_get_current_win() or win]
	for _, f in ipairs(st and st.floats or {}) do
		if api.nvim_win_is_valid(f) then
			out[#out + 1] = f
		end
	end
	return out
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

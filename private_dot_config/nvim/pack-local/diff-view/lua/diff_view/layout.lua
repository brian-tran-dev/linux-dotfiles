-- Session tab layout (specs/layout.md): side menu on the left, main area on the right
-- in one of three shapes: single | multi (old, gutter, new) | conflict3 (ours, gutter,
-- result, gutter, theirs). Owns every session window, their winbars and the title
-- strip that replaces the main area's winbars when a title needs more than one row.
local api = vim.api
local util = require("diff_view.util")
local header = require("diff_view.header")

local M = {}

---@class DVLayout
local L = {}
L.__index = L

local GUTTER = 5

--- Open a new tab for the session. The tab's first window becomes the main area.
---@param opts table config options
function M.open(opts)
	local self = setmetatable({ opts = opts, main = {}, gutters = {}, shape = nil }, L)
	self.origin_tab = api.nvim_get_current_tabpage()
	vim.cmd("tabnew")
	self.tab = api.nvim_get_current_tabpage()
	local win = api.nvim_get_current_win()
	local empty = api.nvim_win_get_buf(win)
	self.placeholder = util.scratch("diff-view")
	vim.bo[self.placeholder].bufhidden = "hide"
	api.nvim_win_set_buf(win, self.placeholder)
	if api.nvim_buf_is_valid(empty) and api.nvim_buf_get_name(empty) == "" and not vim.bo[empty].modified then
		pcall(api.nvim_buf_delete, empty, { force = true })
	end
	self.main = { win }
	self.shape = "single"
	self.group = api.nvim_create_augroup("diff_view_layout", { clear = true })
	-- connector gutters and the title strip are not focusable: bounce the cursor to a
	-- neighbour
	api.nvim_create_autocmd("WinEnter", {
		group = self.group,
		callback = function()
			local cur = api.nvim_get_current_win()
			local prev = vim.fn.win_getid(vim.fn.winnr("#"))
			if self.header and cur == self.header.win then
				local target = (prev ~= cur and self:owns(prev) and api.nvim_win_is_valid(prev)) and prev
					or self:panes()[1]
				vim.schedule(function()
					if target and api.nvim_win_is_valid(target) then
						api.nvim_set_current_win(target)
					end
				end)
				return
			end
			if self:header_open() then
				self:draw_header() -- the focused panel's title is highlighted
			end
			if not self.gutters[cur] then
				return
			end
			local order = self:main_windows()
			for i, w in ipairs(order) do
				if w == cur then
					local target = (order[i - 1] == prev) and order[i + 1] or order[i - 1]
					target = target or order[i + 1] or order[i - 1]
					if target and api.nvim_win_is_valid(target) then
						vim.schedule(function()
							if api.nvim_win_is_valid(target) then
								api.nvim_set_current_win(target)
							end
						end)
					end
					return
				end
			end
		end,
	})
	-- titles re-flow when panel widths change; drawn later if the tab was not current
	api.nvim_create_autocmd("WinResized", {
		group = self.group,
		callback = function()
			if self.titles and api.nvim_get_current_tabpage() == self.tab then
				self:render_titles()
			end
		end,
	})
	api.nvim_create_autocmd("TabEnter", {
		group = self.group,
		callback = function()
			if self.titles_dirty and api.nvim_get_current_tabpage() == self.tab then
				self:render_titles()
			end
		end,
	})
	return self
end

function L:valid()
	return self.tab and api.nvim_tabpage_is_valid(self.tab)
end

local function set_wo(win, opts)
	if not api.nvim_win_is_valid(win) then
		return
	end
	for k, v in pairs(opts) do
		pcall(api.nvim_set_option_value, k, v, { scope = "local", win = win })
	end
end

--- Window options for a main-area pane (call after its buffer is set).
---@param win integer
---@param shape? string
function L:pane_options(win, shape)
	vim.w[win].scrollbar = true -- show the scrollbar (pack-local/scrollbar) on diff panes
	-- sticky scope lines (pack-local/sticky-scroll) on diff panes too, although their
	-- buffers are scratch buffers; diffctl.scope gives them the pane's syntax colours,
	-- the diff colours stay off them (the editor's background, as on other files)
	vim.w[win].sticky_scroll = true
	vim.w[win].sticky_scroll_plain = require("diff_view.highlights").line_groups
	-- scopes from treesitter folds on every pane: the old sides are scratch buffers aerial
	-- has no symbols for, and both sides of a diff should stick alike
	vim.w[win].sticky_scroll_models = { "folds", "indent" }
	set_wo(win, {
		number = true,
		signcolumn = "auto",
		foldcolumn = "0",
		foldenable = false,
		cursorline = false,
	})
	-- soft-wrapped panes (option wrap_filetypes, util.set_soft_wrap) keep their wrap
	if (shape or self.shape) ~= "single" and not vim.w[win].diff_view_soft_wrap then
		set_wo(win, { wrap = false })
	end
end

function L:gutter_options(win)
	set_wo(win, {
		number = false,
		relativenumber = false,
		signcolumn = "no",
		foldcolumn = "0",
		statuscolumn = "",
		wrap = false,
		cursorline = false,
		winfixwidth = true,
		list = false,
		spell = false,
		winbar = " ",
		fillchars = "eob: ",
	})
end

--- Side menu window: open (with `buf`) or close.
---@param buf integer|nil
---@param focus? boolean
function L:open_side(buf, focus)
	if not self:valid() then
		return
	end
	if self.side_win and api.nvim_win_is_valid(self.side_win) then
		if buf then
			util.set_win_buf(self.side_win, buf)
		end
		if focus then
			api.nvim_set_current_win(self.side_win)
		end
		return self.side_win
	end
	local first = self.main[1]
	if not (first and api.nvim_win_is_valid(first)) then
		first = api.nvim_tabpage_get_win(self.tab)
	end
	local win = api.nvim_open_win(buf or self.placeholder, focus or false, {
		split = "left",
		win = -1,
		width = self.opts.side_width,
	})
	self.side_win = win
	set_wo(win, {
		winfixwidth = true,
		winfixbuf = true,
		number = false,
		relativenumber = false,
		signcolumn = "no",
		foldcolumn = "0",
		statuscolumn = "",
		wrap = false,
		cursorline = true,
		list = false,
		spell = false,
	})
	api.nvim_win_set_width(win, self.opts.side_width)
	return win
end

function L:close_side()
	if self.side_win and api.nvim_win_is_valid(self.side_win) then
		-- never close the last window of the tab (floats, e.g. scrollbars, do not count)
		local normal = 0
		for _, w in ipairs(api.nvim_tabpage_list_wins(self.tab)) do
			if api.nvim_win_get_config(w).relative == "" then
				normal = normal + 1
			end
		end
		if normal > 1 then
			api.nvim_win_close(self.side_win, true)
		end
	end
	self.side_win = nil
end

function L:side_open()
	return self.side_win ~= nil and api.nvim_win_is_valid(self.side_win)
end

--- All main-area windows (panes and gutters) in left-to-right order.
function L:main_windows()
	local out = {}
	for _, w in ipairs(self.main) do
		if api.nvim_win_is_valid(w) then
			out[#out + 1] = w
		end
	end
	return out
end

--- Main-area panes without gutters, in panel order.
function L:panes()
	local out = {}
	for _, w in ipairs(self:main_windows()) do
		if not self.gutters[w] then
			out[#out + 1] = w
		end
	end
	return out
end

--- Is `win` one of this session's windows (side or main area)?
function L:owns(win)
	if win == self.side_win or (self.header and win == self.header.win) then
		return true
	end
	for _, w in ipairs(self.main) do
		if w == win then
			return true
		end
	end
	return false
end

local function new_split(self, buf, anchor, width)
	local w = api.nvim_open_win(buf or self.placeholder, false, { split = "right", win = anchor, width = width })
	return w
end

--- Rebuild the main area as `shape`. Returns the windows:
--- single → { main }; multi → { left, gutter, right }; conflict3 → { ours, g1, result, g2, theirs }.
---@param shape "single"|"multi"|"conflict3"
function L:set_main(shape)
	local wins = self:main_windows()
	local primary = wins[1]
	if not primary then
		-- every main window was closed: make one right of the side menu (the title
		-- strip, left alone, would end up beside it)
		self:close_header()
		local anchor = (self.side_win and api.nvim_win_is_valid(self.side_win)) and self.side_win
			or api.nvim_tabpage_get_win(self.tab)
		primary = api.nvim_open_win(self.placeholder, false, { split = "right", win = anchor })
	end
	for i = #wins, 2, -1 do
		pcall(api.nvim_win_close, wins[i], true)
	end
	util.set_win_buf(primary, self.placeholder)
	self.gutters = {}
	self.shape = shape
	if shape == "single" then
		self.main = { primary }
		set_wo(primary, { winbar = "" })
		return { primary }
	end
	local total = api.nvim_win_get_width(primary)
	if shape == "multi" then
		local right = new_split(self, nil, primary)
		local gutter = new_split(self, nil, primary, GUTTER)
		self.gutters[gutter] = true
		self.main = { primary, gutter, right }
		self:gutter_options(gutter)
		local each = math.max(10, math.floor((total - GUTTER - 2) / 2))
		api.nvim_win_set_width(primary, each)
		api.nvim_win_set_width(gutter, GUTTER)
		return { primary, gutter, right }
	end
	-- conflict3
	local theirs = new_split(self, nil, primary)
	local g2 = new_split(self, nil, primary, GUTTER)
	local result = new_split(self, nil, primary)
	local g1 = new_split(self, nil, primary, GUTTER)
	self.gutters[g1], self.gutters[g2] = true, true
	self.main = { primary, g1, result, g2, theirs }
	self:gutter_options(g1)
	self:gutter_options(g2)
	local each = math.max(10, math.floor((total - 2 * GUTTER - 4) / 3))
	api.nvim_win_set_width(primary, each)
	api.nvim_win_set_width(result, each)
	api.nvim_win_set_width(g1, GUTTER)
	api.nvim_win_set_width(g2, GUTTER)
	return { primary, g1, result, g2, theirs }
end

local function set_winbar(win, value)
	if api.nvim_win_is_valid(win) and vim.wo[win].winbar ~= value then
		pcall(api.nvim_set_option_value, "winbar", value, { scope = "local", win = win })
	end
end

-- "[N] title"; when too long, Neovim cuts the title's start, never the number.
local function winbar_text(num, title)
	return ("%%#DiffViewPanelNumber#[%d]%%* %%<%s"):format(num, (title:gsub("%%", "%%%%")))
end

--- Set the side menu's winbar: "[N] title".
function L:winbar(win, num, title)
	set_winbar(win, winbar_text(num, util.sanitize(title or "")))
end

----------------------------------------------------------------------------------------
-- Main-area panel titles: one winbar row each while every title fits; otherwise a
-- title strip above the main area where each title wraps over its own panel's
-- columns. The strip is a split (the rows it takes push the panels down) whose last
-- row is its status line, with a float drawn over both (a split's status line
-- belongs to the statusline plugin).
----------------------------------------------------------------------------------------

--- Titles for the main-area panes: { { win, num, title }, ... }.
function L:set_titles(list)
	self.titles = {}
	for _, t in ipairs(list) do
		if api.nvim_win_is_valid(t[1]) then
			self.titles[t[1]] = { num = t[2], title = util.sanitize(t[3] or "") }
		end
	end
	self:render_titles()
end

function L:header_open()
	return self.header ~= nil and self.header.win ~= nil and api.nvim_win_is_valid(self.header.win)
end

-- Rows from the top of the main area to the bottom of its panes.
function L:_main_rows()
	local p = self:panes()[1]
	local info = p and vim.fn.getwininfo(p)[1]
	if not info then
		return 0
	end
	local rows = info.height + (info.winbar or 0)
	if self:header_open() then
		rows = rows + api.nvim_win_get_height(self.header.win) + 1
	end
	return rows
end

function L:render_titles()
	if not (self:valid() and self.titles) then
		return
	end
	local max_lines = math.max(1, self.opts.title_max_lines or 3)
	local plan, height = {}, 1
	for _, win in ipairs(self:panes()) do
		local t = self.titles[win]
		if t then
			plan[win] = header.title_lines(t.num, t.title, api.nvim_win_get_width(win), max_lines)
			height = math.max(height, #plan[win].lines)
		end
	end
	local here = api.nvim_get_current_tabpage() == self.tab
	self.titles_dirty = not here
	if height > 1 and here and self:_main_rows() >= height + 4 and self:_open_header(height) then
		for _, win in ipairs(self:main_windows()) do
			set_winbar(win, "")
		end
		self.header.plan, self.header.height = plan, height
		self:draw_header()
		return
	end
	self:close_header()
	for _, win in ipairs(self:panes()) do
		local t = self.titles[win]
		set_winbar(win, t and winbar_text(t.num, t.title) or "")
	end
	for g in pairs(self.gutters) do
		set_winbar(g, " ") -- keeps gutter rows level with the panes' rows
	end
end

function L:_open_header(height)
	local h = self.header or {}
	self.header = h
	local rows = height - 1 -- the split's status line is the last row
	if self:header_open() then
		if api.nvim_win_get_height(h.win) ~= rows then
			pcall(api.nvim_win_set_height, h.win, rows)
		end
		return true
	end
	local mains = self:main_windows()
	local widths = {}
	for _, w in ipairs(mains) do
		widths[w] = api.nvim_win_get_width(w)
	end
	-- the split below takes rows from the side menu too until it moves back: Neovim
	-- scrolls a window that shrinks and grows again, so the tree would jump (and its
	-- sticky header take that for a scroll and move the cursor)
	local side_view = self:side_open() and api.nvim_win_call(self.side_win, vim.fn.winsaveview)
	if not (h.buf and api.nvim_buf_is_valid(h.buf)) then
		h.buf = util.scratch("titles")
		vim.bo[h.buf].bufhidden = "hide"
	end
	local ok, win = pcall(api.nvim_open_win, h.buf, false, { split = "above", win = -1, height = rows, noautocmd = true })
	if not ok then
		return false
	end
	h.win = win
	set_wo(win, {
		winfixheight = true,
		winfixbuf = true,
		number = false,
		relativenumber = false,
		signcolumn = "no",
		foldcolumn = "0",
		statuscolumn = "",
		wrap = false,
		cursorline = false,
		list = false,
		spell = false,
		winbar = "",
		fillchars = "eob: ",
	})
	-- the strip spans the main area only: the side menu moves back to the full height
	if self:side_open() then
		local sw = api.nvim_win_get_width(self.side_win)
		pcall(api.nvim_win_set_config, self.side_win, { split = "left", win = -1 })
		pcall(api.nvim_win_set_width, self.side_win, sw)
	end
	for i = 1, #mains - 1 do
		pcall(api.nvim_win_set_width, mains[i], widths[mains[i]])
	end
	pcall(api.nvim_win_set_height, win, rows)
	if side_view and self:side_open() then
		api.nvim_win_call(self.side_win, function()
			vim.fn.winrestview(side_view)
		end)
	end
	return true
end

function L:close_header()
	local h = self.header
	if not h then
		return
	end
	if h.float and api.nvim_win_is_valid(h.float) then
		pcall(api.nvim_win_close, h.float, true)
	end
	h.float = nil
	if h.win and api.nvim_win_is_valid(h.win) then
		local mains = self:main_windows()
		local widths = {}
		for _, w in ipairs(mains) do
			widths[w] = api.nvim_win_get_width(w)
		end
		pcall(api.nvim_win_close, h.win, true)
		for i = 1, #mains - 1 do
			pcall(api.nvim_win_set_width, mains[i], widths[mains[i]])
		end
	end
	h.win = nil
end

local header_ns = api.nvim_create_namespace("diff_view_header")

--- (Re)draw the title float over the strip.
function L:draw_header()
	local h = self.header
	if not (h and self:header_open() and h.plan) then
		return
	end
	local info = vim.fn.getwininfo(h.win)[1]
	local total, height = info.width, h.height
	local cur = api.nvim_get_current_win()
	local cols = {}
	for _, w in ipairs(self:main_windows()) do
		local wi = vim.fn.getwininfo(w)[1]
		local p = h.plan[w]
		cols[#cols + 1] = {
			offset = wi.wincol - info.wincol,
			width = wi.width,
			prefix = p and p.prefix,
			lines = p and p.lines,
			current = w == cur,
		}
	end
	local sep = vim.opt.fillchars:get().vert or "│"
	local lines, hls = header.render(cols, total, height, sep)
	if not (h.fbuf and api.nvim_buf_is_valid(h.fbuf)) then
		h.fbuf = util.scratch()
		vim.bo[h.fbuf].bufhidden = "hide"
	end
	util.set_lines(h.fbuf, lines)
	api.nvim_buf_clear_namespace(h.fbuf, header_ns, 0, -1)
	for _, hl in ipairs(hls) do
		pcall(api.nvim_buf_set_extmark, h.fbuf, header_ns, hl[1], hl[2], {
			end_col = hl[3],
			hl_group = hl[4],
			priority = hl[5] or 50,
		})
	end
	local cfg = {
		relative = "win",
		win = h.win,
		row = 0,
		col = 0,
		width = total,
		height = height,
		focusable = false,
		style = "minimal",
		zindex = 20,
	}
	if h.float and api.nvim_win_is_valid(h.float) then
		api.nvim_win_set_config(h.float, cfg)
	else
		cfg.noautocmd = true
		h.float = api.nvim_open_win(h.fbuf, false, cfg)
		vim.wo[h.float].winhighlight = "Normal:WinBarNC"
	end
end

--- Focusable panels in number order: side menu first (when open), then panes.
function L:panels()
	local out = {}
	if self:side_open() then
		out[1] = self.side_win
	else
		out[1] = false
	end
	for _, w in ipairs(self:panes()) do
		out[#out + 1] = w
	end
	return out
end

--- Close the session tab (going back to the origin tab).
function L:close()
	pcall(api.nvim_del_augroup_by_id, self.group)
	if not self:valid() then
		return
	end
	local tabs = api.nvim_list_tabpages()
	if #tabs == 1 then
		vim.cmd("tabnew")
	end
	if self.origin_tab and api.nvim_tabpage_is_valid(self.origin_tab) and self.origin_tab ~= self.tab then
		api.nvim_set_current_tabpage(self.origin_tab)
	end
	if api.nvim_tabpage_is_valid(self.tab) then
		local nr = api.nvim_tabpage_get_number(self.tab)
		pcall(vim.cmd, "tabclose! " .. nr)
	end
	for _, b in ipairs({ self.placeholder, self.header and self.header.buf, self.header and self.header.fbuf }) do
		if b and api.nvim_buf_is_valid(b) then
			pcall(api.nvim_buf_delete, b, { force = true })
		end
	end
	self.header = nil
end

M.GUTTER = GUTTER

return M

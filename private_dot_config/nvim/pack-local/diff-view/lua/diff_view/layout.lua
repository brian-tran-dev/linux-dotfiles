-- Session tab layout (specs/layout.md): side menu on the left, main area on the right
-- in one of three shapes: single | multi (old, gutter, new) | conflict3 (ours, gutter,
-- result, gutter, theirs). Owns every non-floating session window and their winbars.
local api = vim.api
local util = require("diff_view.util")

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
	-- connector gutters are not focusable: bounce the cursor to a neighbour
	api.nvim_create_autocmd("WinEnter", {
		group = self.group,
		callback = function()
			local cur = api.nvim_get_current_win()
			if not self.gutters[cur] then
				return
			end
			local prev = vim.fn.win_getid(vim.fn.winnr("#"))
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
	set_wo(win, {
		number = true,
		signcolumn = "auto",
		foldcolumn = "0",
		foldenable = false,
		cursorline = false,
	})
	if (shape or self.shape) ~= "single" then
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
		-- never close the last window of the tab
		if #api.nvim_tabpage_list_wins(self.tab) > 1 then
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
	if win == self.side_win then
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
		-- every main window was closed: make one right of the side menu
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

--- Set a panel winbar: "[N] title".
function L:winbar(win, num, title)
	if not api.nvim_win_is_valid(win) then
		return
	end
	local t = util.sanitize(title or ""):gsub("%%", "%%%%")
	local bar = ("%%#DiffViewPanelNumber#[%d]%%* %s"):format(num, t)
	pcall(api.nvim_set_option_value, "winbar", bar, { scope = "local", win = win })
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
	if self.placeholder and api.nvim_buf_is_valid(self.placeholder) then
		pcall(api.nvim_buf_delete, self.placeholder, { force = true })
	end
end

M.GUTTER = GUTTER

return M

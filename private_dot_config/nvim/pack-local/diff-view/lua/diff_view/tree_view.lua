-- Side-menu file tree rendering, keys and sticky ancestor header (specs/file-tree.md).
-- Highlights are ephemeral extmarks set by a decoration provider only for drawn rows.
local api = vim.api
local util = require("diff_view.util")
local marks = require("diff_view.marks")
local keys = require("diff_view.keys")

local M = {}

local ns = api.nvim_create_namespace("diff_view_tree")
local sticky_ns = api.nvim_create_namespace("diff_view_tree_sticky")

---@type table<integer, table> buf -> view
local by_buf = {}

local icons_mod
local function icon_for(kind, name)
	if icons_mod == nil then
		local ok, m = pcall(require, "mini.icons")
		icons_mod = ok and m or false
	end
	if not icons_mod then
		return kind == "directory" and "" or "", nil
	end
	local ok, icon, hl = pcall(icons_mod.get, kind, name)
	if ok then
		return icon, hl
	end
	return "", nil
end

local function count_text(n)
	if n.kind == "file" and n.file.binary then
		return "bin", { { 0, 3, "DiffViewCount" } }
	end
	local parts, hls = {}, {}
	local pos = 0
	if n.added > 0 or (n.removed == 0) then
		local s = "+" .. n.added
		parts[#parts + 1] = s
		hls[#hls + 1] = { pos, pos + #s, "DiffViewCountAdd" }
		pos = pos + #s + 1
	end
	if n.removed > 0 then
		local s = "−" .. n.removed
		parts[#parts + 1] = s
		hls[#hls + 1] = { pos, pos + #s, "DiffViewCountDelete" }
	end
	if n.kind == "file" and n.file.added == nil and n.file.removed == nil then
		return "", {}
	end
	return table.concat(parts, " "), hls
end

local function status_hl(kind, ch, col)
	if ch == " " then
		return nil
	end
	if kind == "conflict" then
		return "DiffViewStatusConflict"
	end
	if ch == "?" then
		return "DiffViewStatusUntracked"
	end
	if kind == "working" then
		return col == 1 and "DiffViewStatusStaged" or "DiffViewStatusUnstaged"
	end
	return "DiffViewStatusStaged"
end

---@class DVTreeView
local TV = {}
TV.__index = TV

--- Build one row: text and highlight spans { start, end, group }.
function TV:row(idx, width)
	local n = self.tree.nodes[idx]
	local indent = string.rep("  ", n.depth)
	local text, hls = indent, {}
	local function add(s, group)
		if s == "" then
			return
		end
		if group then
			hls[#hls + 1] = { #text, #text + #s, group }
		end
		text = text .. s
	end
	local name_start, name_end
	if n.kind == "dir" then
		add(n.expanded and "▾ " or "▸ ", "DiffViewDim")
		if self.opts.icons then
			local ic, ihl = icon_for("directory", n.name)
			if ic ~= "" then
				add(ic .. " ", ihl or "DiffViewDir")
			end
		end
		name_start = #text
		add(util.sanitize(n.name) .. "/", "DiffViewDir")
		name_end = #text
	else
		local f = n.file
		local st = f.status or ""
		for c = 1, #st do
			add(st:sub(c, c), status_hl(f.kind, st:sub(c, c), c))
		end
		add(" ")
		if self.opts.icons then
			local ic, ihl = icon_for("file", n.name)
			if ic ~= "" then
				add(ic .. " ", ihl)
			end
		end
		name_start = #text
		add(util.sanitize(n.name))
		name_end = #text
		if f.resolved then
			add(" ✓", "DiffViewResolved")
		end
		if f.old_path then
			add("  ← " .. util.sanitize(f.old_path), "DiffViewOldPath")
		end
	end
	local right, rhls = count_text(n)
	if right ~= "" then
		local pad = width - api.nvim_strwidth(text) - api.nvim_strwidth(right) - 1
		if pad < 1 then
			pad = 1
		end
		text = text .. string.rep(" ", pad)
		local base = #text
		text = text .. right
		for _, h in ipairs(rhls) do
			hls[#hls + 1] = { base + h[1], base + h[2], h[3] }
		end
	end
	-- marks
	local mstate = self.mark_state[idx]
	if mstate == "full" then
		table.insert(hls, 1, { 0, -1, "DiffViewMarked" })
	elseif mstate == "partial" then
		table.insert(hls, 1, { name_start, name_end, "DiffViewMarkedPartial" })
	end
	return text, hls
end

function TV:width()
	if self.win and api.nvim_win_is_valid(self.win) then
		return api.nvim_win_get_width(self.win) - (vim.wo[self.win].number and 4 or 0)
	end
	return self.opts.side_width
end

--- Recompute which files/folders are marked (after marks change or a refresh).
function TV:recompute_marks()
	local st = {}
	local nodes = self.tree.nodes
	local counts = {}
	for i = #nodes, 1, -1 do
		local n = nodes[i]
		if n.kind == "file" then
			local m = marks.is_marked(self.root, n.file)
			if m then
				st[i] = "full"
			end
			counts[i] = m and 1 or 0
		else
			local c, j = 0, i + 1
			while j < n.last do
				c = c + (counts[j] or 0)
				j = nodes[j].last
			end
			counts[i] = c
			if c > 0 then
				st[i] = (c == n.count) and "full" or "partial"
			end
		end
	end
	self.mark_state = st
	self.mark_counts = counts
end

--- Render rows (keeps the cursor on the same node when possible).
function TV:render(keep_node)
	local width = self:width()
	local rows = self.tree:visible()
	local lines, hl = {}, {}
	for r, idx in ipairs(rows) do
		lines[r], hl[r] = self:row(idx, width)
	end
	if #lines == 0 then
		lines = { self.empty_text or "No changes" }
		hl = { { { 0, -1, "DiffViewDim" } } }
	end
	self.rows = rows
	self.row_of = {}
	for r, idx in ipairs(rows) do
		self.row_of[idx] = r
	end
	self.hl = hl
	util.set_lines(self.buf, lines)
	if keep_node and self.row_of[keep_node] and self.win and api.nvim_win_is_valid(self.win) then
		pcall(api.nvim_win_set_cursor, self.win, { self.row_of[keep_node], 0 })
	end
	self:update_sticky()
end

--- Node index under the cursor.
function TV:current()
	if not (self.win and api.nvim_win_is_valid(self.win)) then
		return self.rows and self.rows[1]
	end
	local r = api.nvim_win_get_cursor(self.win)[1]
	return self.rows and self.rows[r]
end

function TV:goto_node(idx)
	if not idx then
		return
	end
	if not self.row_of[idx] then
		self.tree:reveal(idx)
		self:render()
	end
	if self.win and api.nvim_win_is_valid(self.win) and self.row_of[idx] then
		api.nvim_win_set_cursor(self.win, { self.row_of[idx], 0 })
	end
end

--- Replace the tree (refresh) keeping the cursor path.
function TV:set_tree(tree, cursor_path)
	self.tree = tree
	self:recompute_marks()
	self:render()
	if cursor_path then
		local idx = tree:find(cursor_path)
		if idx then
			self:goto_node(idx)
		end
	end
end

----------------------------------------------------------------------------------------
-- Sticky ancestor header
----------------------------------------------------------------------------------------

function TV:close_sticky()
	if self.sticky_win and api.nvim_win_is_valid(self.sticky_win) then
		api.nvim_win_close(self.sticky_win, true)
	end
	self.sticky_win = nil
	self._sticky_anc = nil
end

--- Keep the list from scrolling past its end: the last row stays at the bottom
--- (mouse wheel and CTRL-E would otherwise scroll it up to the top of the window).
function TV:_clamp_scroll(win, top, height)
	local count = api.nvim_buf_line_count(self.buf)
	local max_top = math.max(1, count - height + 1)
	if top <= max_top then
		return top
	end
	local view = api.nvim_win_call(win, vim.fn.winsaveview)
	view.topline = max_top
	view.lnum = math.max(max_top, math.min(view.lnum, count))
	api.nvim_win_call(win, function()
		vim.fn.winrestview(view)
	end)
	return vim.fn.line("w0", win)
end

function TV:update_sticky()
	local win = self.win
	if not (win and api.nvim_win_is_valid(win)) or not self.rows or #self.rows == 0 then
		self._last_top = nil
		return self:close_sticky()
	end
	local height = api.nvim_win_get_height(win)
	local top = self:_clamp_scroll(win, vim.fn.line("w0", win), height)
	local cap = math.floor(height / 2)
	-- the view moved down (wheel, CTRL-E, CTRL-D): the cursor follows below the header;
	-- otherwise the cursor moved up into it (k, gg…): the view scrolls back instead
	local scrolled_down = self._last_top ~= nil and top > self._last_top
	self._last_top = top
	local function hidden_ancestors(k)
		local idx = self.rows[math.min(#self.rows, top + k)]
		if not idx then
			return {}
		end
		local out = {}
		for _, a in ipairs(self.tree:ancestors(idx)) do
			local r = self.row_of[a]
			if r and r < top + k then
				table.insert(out, 1, a) -- outermost first
			end
		end
		return out
	end
	local anc = {}
	local k = 0
	for _ = 1, 4 do
		anc = hidden_ancestors(k)
		if #anc > cap then
			anc = { unpack(anc, #anc - cap + 1) } -- keep the deepest
		end
		if #anc == k then
			break
		end
		k = #anc
	end
	if #anc == 0 or cap == 0 then
		return self:close_sticky()
	end
	-- keep the cursor out from under the header
	local cur = api.nvim_win_get_cursor(win)[1]
	local below = top + #anc
	if cur < below and top > 1 and scrolled_down and below <= api.nvim_buf_line_count(self.buf) then
		api.nvim_win_set_cursor(win, { below, 0 })
	elseif cur < below and top > 1 and not self._scrolling then
		self._scrolling = true
		local view = api.nvim_win_call(win, vim.fn.winsaveview)
		view.topline = math.max(1, cur - #anc)
		api.nvim_win_call(win, function()
			vim.fn.winrestview(view)
		end)
		self._scrolling = false
		return self:update_sticky()
	end
	local width = api.nvim_win_get_width(win)
	local lines, hls = {}, {}
	for i, a in ipairs(anc) do
		lines[i], hls[i] = self:row(a, self:width())
	end
	self._sticky_anc = anc
	if not (self.sticky_buf and api.nvim_buf_is_valid(self.sticky_buf)) then
		self.sticky_buf = util.scratch()
		vim.bo[self.sticky_buf].bufhidden = "hide"
	end
	util.set_lines(self.sticky_buf, lines)
	api.nvim_buf_clear_namespace(self.sticky_buf, sticky_ns, 0, -1)
	for i, rowhl in ipairs(hls) do
		local last = i == #lines
		api.nvim_buf_set_extmark(self.sticky_buf, sticky_ns, i - 1, 0, {
			end_row = i,
			end_col = 0,
			hl_group = last and "DiffViewStickySeparator" or "DiffViewSticky",
			hl_eol = true,
			priority = 50,
		})
		for _, h in ipairs(rowhl) do
			local e = h[2] < 0 and #lines[i] or h[2]
			pcall(api.nvim_buf_set_extmark, self.sticky_buf, sticky_ns, i - 1, h[1], {
				end_col = e,
				hl_group = h[3],
				priority = 60,
			})
		end
	end
	local cfg = {
		relative = "win",
		win = win,
		row = 0,
		col = 0,
		width = width,
		height = #lines,
		focusable = false,
		style = "minimal",
		zindex = 15,
		noautocmd = true,
	}
	if self.sticky_win and api.nvim_win_is_valid(self.sticky_win) then
		cfg.noautocmd = nil
		api.nvim_win_set_config(self.sticky_win, cfg)
	else
		self.sticky_win = api.nvim_open_win(self.sticky_buf, false, cfg)
		vim.wo[self.sticky_win].winhighlight = "Normal:DiffViewSticky"
	end
end

----------------------------------------------------------------------------------------
-- Keys
----------------------------------------------------------------------------------------

function TV:toggle_or_open()
	local idx = self:current()
	if not idx then
		return
	end
	local n = self.tree.nodes[idx]
	if n.kind == "dir" then
		n.expanded = not n.expanded
		self:render(idx)
	elseif self.on_open then
		self.on_open(idx)
	end
end

--- Right-click on the tree at buffer line `line` of its window: a folder expands or
--- collapses where it is (the cursor stays on its row unless that row goes away
--- inside the collapsed folder), a file opens like `l`. Clicks pass through the
--- sticky header float to the line under it, so its rows map to their folders.
---@param line integer
function TV:click(line)
	local win = self.win
	if not (win and api.nvim_win_is_valid(win)) or line < 1 then
		return
	end
	local k = line - vim.fn.line("w0", win) + 1
	local idx
	if self._sticky_anc and k >= 1 and k <= #self._sticky_anc then
		idx = self._sticky_anc[k]
	else
		idx = self.rows[line]
	end
	local n = idx and self.tree.nodes[idx]
	if not n then
		return
	end
	if n.kind == "dir" then
		local cur = self:current()
		n.expanded = not n.expanded
		local keep = cur
		if not n.expanded and cur and cur ~= idx and vim.tbl_contains(self.tree:ancestors(cur), idx) then
			keep = idx
		end
		local view = api.nvim_win_call(win, vim.fn.winsaveview)
		self:render(keep)
		-- the rows above stay put: no jump to bring the cursor row into view
		if self.row_of[keep] then
			api.nvim_win_call(win, function()
				vim.fn.winrestview({ topline = view.topline })
			end)
			self:update_sticky()
		end
		return
	end
	self:goto_node(idx)
	if self._previewed == self:_key(idx) then
		if self.on_open then
			self.on_open(idx)
		end
	elseif self.on_activate then
		self.on_activate(idx)
	end
end

function TV:to_parent()
	local idx = self:current()
	if not idx then
		return
	end
	local p = self.tree.nodes[idx].parent
	if p > 0 then
		self:goto_node(p)
	end
end

function TV:sibling(dir)
	local idx = self:current()
	if not idx then
		return
	end
	local n = self.tree.nodes[idx]
	local from = idx
	if n.kind == "file" then
		from = n.parent
		if from == 0 then
			return
		end
	end
	local target = dir > 0 and self.tree:next_sibling(from) or self.tree:prev_sibling(from)
	if target then
		self:goto_node(target)
	end
end

function TV:collapse_others()
	local idx = self:current()
	if not idx then
		return
	end
	local n = self.tree.nodes[idx]
	self.tree:collapse_others(idx)
	local keep = n.kind == "dir" and idx or (n.parent > 0 and n.parent or idx)
	self:render(self.row_of and self.row_of[idx] and idx or keep)
	if not self.row_of[idx] then
		self:goto_node(keep)
	else
		self:goto_node(idx)
	end
end

function TV:expand_all()
	local idx = self:current()
	self.tree:expand_all()
	self:render(idx)
end

function TV:files_at_cursor()
	local idx = self:current()
	if not idx then
		return {}
	end
	local out = {}
	for _, k in ipairs(self.tree:files_in(idx)) do
		out[#out + 1] = self.tree.nodes[k].file
	end
	return out
end

function TV:all_files()
	local out = {}
	for _, k in ipairs(self.tree:file_nodes()) do
		out[#out + 1] = self.tree.nodes[k].file
	end
	return out
end

function TV:marks_changed()
	self:recompute_marks()
	self:render(self:current())
	if self.on_marks then
		self.on_marks()
	end
end

function TV:copy()
	local idx = self:current()
	if not idx then
		return
	end
	local n = self.tree.nodes[idx]
	require("diff_view.copy").open(self.win, self.root, n.path, n.kind == "dir")
end

-- `o` is not here: like `l` and `<CR>` it expands / collapses a folder
local NOOP = { "i", "a", "I", "A", "O", "c", "C", "s", "S", "x", "X", "d", "D", "p", "P", "r", "R", "J", "u", "<C-r>" }

function TV:map_keys()
	local buf = self.buf
	local function map(lhs, fn, desc)
		keys.map(buf, "n", lhs, fn, { desc = desc, nowait = #lhs == 1 })
	end
	for _, k in ipairs(NOOP) do
		keys.map(buf, "n", k, function() end, { desc = "diff-view: read-only" })
	end
	for _, lhs in ipairs({ "<CR>", "l", "o", "<Right>" }) do
		map(lhs, function()
			self:toggle_or_open()
		end, "Expand/collapse folder or open diff")
	end
	map("h", function()
		self:to_parent()
	end, "Parent folder")
	map("<Left>", function()
		self:to_parent()
	end, "Parent folder")
	map("<leader>j", function()
		self:sibling(1)
	end, "Next sibling")
	map("<leader>k", function()
		self:sibling(-1)
	end, "Previous sibling")
	map("ca", function()
		self:collapse_others()
	end, "Collapse other folders")
	map("sa", function()
		self:expand_all()
	end, "Expand all folders")
	map("y", function()
		self:copy()
	end, "Copy path")
	map("mv", function()
		marks.mark(self.root, self:files_at_cursor())
		self:marks_changed()
	end, "Mark as read")
	map("md", function()
		marks.unmark(self:files_at_cursor())
		self:marks_changed()
	end, "Unmark")
	map("mc", function()
		marks.clear()
		self:marks_changed()
	end, "Clear all marks")
	map("ma", function()
		marks.mark(self.root, self:all_files())
		self:marks_changed()
	end, "Mark all as read")
end

----------------------------------------------------------------------------------------

--- Create the tree view.
---@param o { root: string, tree: DVTree, opts: table, on_preview: fun(idx: integer), on_open: fun(idx: integer), on_activate?: fun(idx: integer), on_marks?: fun(), empty_text?: string }
---   on_open: the shown file was opened (focus it); on_activate: open another file and focus it
function M.new(o)
	local self = setmetatable({
		root = o.root,
		tree = o.tree,
		opts = o.opts,
		on_preview = o.on_preview,
		on_open = o.on_open,
		on_activate = o.on_activate,
		on_marks = o.on_marks,
		empty_text = o.empty_text,
		mark_state = {},
		rows = {},
		row_of = {},
		hl = {},
	}, TV)
	self.buf = util.scratch("Files")
	vim.bo[self.buf].bufhidden = "hide"
	by_buf[self.buf] = self
	self.group = api.nvim_create_augroup("diff_view_tree_" .. self.buf, { clear = true })
	-- what the main area shows, by path (node indices change when a refresh rebuilds
	-- the tree), so landing on it again does not reopen it
	local preview, _, close_preview = util.debounce(o.opts.preview_debounce_ms, function()
		local idx = self:current()
		local key = idx and self:_key(idx)
		if key and key ~= self._previewed and self.on_preview then
			self._previewed = key
			self.on_preview(idx)
		end
	end)
	self._close_preview = close_preview
	api.nvim_create_autocmd("CursorMoved", {
		group = self.group,
		buffer = self.buf,
		callback = function()
			preview()
			self:update_sticky()
		end,
	})
	api.nvim_create_autocmd("WinScrolled", {
		group = self.group,
		callback = function()
			local win = self.win
			if not (win and api.nvim_win_is_valid(win)) then
				return
			end
			local d = (vim.v.event or {})[tostring(win)]
			if not d then
				return
			end
			if d.width and d.width ~= 0 then
				self:render(self:current()) -- right-aligned counts follow the width
			else
				self:update_sticky()
			end
		end,
	})
	-- the header floats over the tree window: it goes when that window does
	api.nvim_create_autocmd("WinClosed", {
		group = self.group,
		callback = function(ev)
			if tonumber(ev.match) == self.win then
				self:close_sticky()
			end
		end,
	})
	self:recompute_marks()
	self:map_keys()
	return self
end

--- The main area now shows node `idx` (opened from elsewhere, e.g. the file
--- picker): the cursor landing on it later does not open it a second time.
function TV:set_previewed(idx)
	self._previewed = self:_key(idx)
end

function TV:_key(idx)
	local n = self.tree.nodes[idx]
	return n and (n.kind .. ":" .. n.path) or nil
end

--- Attach to (or move to) a window.
function TV:set_win(win)
	self.win = win
	util.set_win_buf(win, self.buf)
	self:render(self:current())
end

function TV:destroy()
	self:close_sticky()
	if self._close_preview then
		self._close_preview()
	end
	pcall(api.nvim_del_augroup_by_id, self.group)
	by_buf[self.buf] = nil
	keys.unmap_buf(self.buf)
	if self.sticky_buf and api.nvim_buf_is_valid(self.sticky_buf) then
		api.nvim_buf_delete(self.sticky_buf, { force = true })
	end
	if api.nvim_buf_is_valid(self.buf) then
		api.nvim_buf_delete(self.buf, { force = true })
	end
end

-- Decoration provider: highlights for drawn rows only.
api.nvim_set_decoration_provider(ns, {
	on_win = function(_, _, buf)
		return by_buf[buf] ~= nil
	end,
	on_range = function(_, _, buf, srow, _, erow, ecol)
		local self = by_buf[buf]
		if not self then
			return
		end
		local last = (ecol == 0 and erow > srow) and erow - 1 or erow
		for row = srow, last do
			local rowhl = self.hl[row + 1]
			if rowhl then
				for _, h in ipairs(rowhl) do
					local e = h[2]
					local opts = { end_col = e, hl_group = h[3], ephemeral = true, priority = 100 }
					if e < 0 then
						opts.end_col = 0
						opts.end_row = row + 1
						opts.hl_eol = true
						opts.priority = 90
					end
					pcall(api.nvim_buf_set_extmark, buf, ns, row, h[1], opts)
				end
			end
		end
	end,
})

M._ns = ns
M.status_hl = status_hl
M._by_buf = by_buf

return M

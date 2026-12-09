-- Side-menu file tree rendering, keys and sticky ancestor header (specs/file-tree.md).
-- Highlights are ephemeral extmarks set by a decoration provider only for drawn rows.
local api = vim.api
local util = require("diff_view.util")
local marks = require("diff_view.marks")
local keys = require("diff_view.keys")

local M = {}

local ns = api.nvim_create_namespace("diff_view_tree")
local sticky_ns = api.nvim_create_namespace("diff_view_tree_sticky")
local pad_ns = api.nvim_create_namespace("diff_view_tree_sticky_pad")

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
	local win = self.win and api.nvim_win_is_valid(self.win) and self.win
	local view = win and api.nvim_win_call(win, vim.fn.winsaveview)
	util.set_lines(self.buf, lines)
	-- replacing the lines can drop the blank rows above the first one and the view's
	-- place in them: put both back, or the header would take it for a scroll
	local pad = self._pad
	self._pad = nil
	self:_set_pad(pad or 0)
	if view and view.topline == 1 and view.topfill > 0 then
		api.nvim_win_call(win, function()
			vim.fn.winrestview({ topline = 1, topfill = view.topfill })
		end)
	end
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
-- Sticky ancestor header: the cursor row's folders as one path line
----------------------------------------------------------------------------------------

function TV:close_sticky()
	if self.sticky_win and api.nvim_win_is_valid(self.sticky_win) then
		api.nvim_win_close(self.sticky_win, true)
	end
	self.sticky_win = nil
	self._sticky_segs = nil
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

--- Lay out folder names as a path that wraps after its slashes; it ends with a slash
--- too, as folder rows do. `parts`: { { text, idx } } outermost first (`idx`: the folder
--- node a click maps to).
--- Returns { lines, hls = per line { { start, end, group } }, segs = per line
--- { { first_col, last_col, idx } } (display columns, 0-based, end exclusive) }, or nil.
--- Rows beyond `max_lines` (a window too short for the whole path) drop the outermost
--- names behind `…/`.
function M.path_layout(parts, width, max_lines)
	if #parts == 0 or max_lines < 1 then
		return nil
	end
	local limit = math.max(2, width - 1) -- one column of padding on each side
	local function layout(from)
		local out = { lines = {}, hls = {}, segs = {} }
		local text, w, lh, ls = " ", 1, {}, {}
		local function flush()
			out.lines[#out.lines + 1], out.hls[#out.hls + 1], out.segs[#out.segs + 1] = text, lh, ls
			text, w, lh, ls = " ", 1, {}, {}
		end
		local function put(s, group, idx)
			local sw = api.nvim_strwidth(s)
			lh[#lh + 1] = { #text, #text + #s, group }
			if idx then
				ls[#ls + 1] = { w, w + sw, idx }
			end
			text, w = text .. s, w + sw
		end
		local units = {}
		if from > 1 then
			units[1] = { text = "…", group = "DiffViewDim", idx = parts[from - 1].idx }
		end
		for i = from, #parts do
			units[#units + 1] = { text = parts[i].text, group = "DiffViewStickyPath", idx = parts[i].idx }
		end
		for _, unit in ipairs(units) do
			local slash = true
			local need = api.nvim_strwidth(unit.text) + (slash and 1 or 0)
			-- a name that does not fit goes to the next row, unless it is wider than a
			-- whole row anyway: then it starts here (when a fair part of the row is left)
			if w > 1 and w + need > limit and (1 + need <= limit or limit - w < 8) then
				flush()
			end
			local s = unit.text
			-- a name wider than a whole row is cut over several rows
			while w + api.nvim_strwidth(s) + (slash and 1 or 0) > limit and api.nvim_strwidth(s) > 1 do
				local take, n = "", 0
				for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
					local cw = api.nvim_strwidth(ch)
					if w + api.nvim_strwidth(take) + cw > limit then
						break
					end
					take, n = take .. ch, n + #ch
				end
				if n == 0 then
					break
				end
				put(take, unit.group, unit.idx)
				s = s:sub(n + 1)
				flush()
			end
			put(s, unit.group, unit.idx)
			if slash then
				put("/", "DiffViewStickySlash", unit.idx)
			end
		end
		flush()
		return out
	end
	local res
	for from = 1, #parts do
		res = layout(from)
		if #res.lines <= max_lines then
			return res
		end
	end
	for _, key in ipairs({ "lines", "hls", "segs" }) do
		res[key] = { unpack(res[key], #res[key] - max_lines + 1) }
	end
	return res
end

--- Folder names of folder `dir` itself and every folder above it, outermost first.
function TV:_path_parts(dir)
	local chain = { dir }
	for _, a in ipairs(self.tree:ancestors(dir)) do
		chain[#chain + 1] = a
	end
	local parts = {}
	for i = #chain, 1, -1 do
		local a = chain[i]
		for piece in self.tree.nodes[a].name:gmatch("[^/]+") do -- folder chains (a/b/c) are one node
			parts[#parts + 1] = { text = util.sanitize(piece), idx = a }
		end
	end
	return parts
end

--- Folder names for the header of node `idx`, outermost first, or nil for a top-level
--- row (no folders).
function TV:_sticky_parts(idx)
	local n = idx and self.tree.nodes[idx]
	if not n or n.parent == 0 then
		return nil
	end
	return self:_path_parts(n.parent)
end

--- Whether the tree has a folder (the header is shown only then). Cached per tree.
function TV:_has_dirs()
	if self._dirs_tree ~= self.tree then
		self._dirs_tree, self._dirs = self.tree, false
		for _, n in ipairs(self.tree.nodes) do
			if n.kind == "dir" then
				self._dirs = true
				break
			end
		end
	end
	return self._dirs
end

--- Blank virtual rows above the first row: at the top of the list the header sits on
--- them instead of hiding the first rows.
function TV:_set_pad(rows)
	if self._pad == rows then
		return
	end
	self._pad = rows
	api.nvim_buf_clear_namespace(self.buf, pad_ns, 0, -1)
	if rows > 0 and api.nvim_buf_line_count(self.buf) > 0 then
		local virt = {}
		for i = 1, rows do
			virt[i] = { { "", "" } }
		end
		api.nvim_buf_set_extmark(self.buf, pad_ns, 0, 0, { virt_lines = virt, virt_lines_above = true })
	end
end

--- First row shown in `win`, counting the blank rows above row 1 as 0, -1, …
function TV:_edge(win)
	local v = api.nvim_win_call(win, vim.fn.winsaveview)
	return v.topline - (v.topline == 1 and v.topfill or 0)
end

function TV:_set_edge(win, e)
	local v = api.nvim_win_call(win, vim.fn.winsaveview)
	if e >= 1 then
		v.topline, v.topfill = e, 0
	else
		v.topline, v.topfill = 1, 1 - e
	end
	api.nvim_win_call(win, function()
		vim.fn.winrestview(v)
	end)
end

--- Show or update the header: always there while the tree has folders, showing every
--- folder of the cursor row (blank on a top-level row), as tall as that path needs (at
--- least one row). It never covers the cursor: when the cursor ends up under it (k, a
--- jump such as gg, or the header growing) the list scrolls by just the rows needed to
--- bring the cursor out right below it; when the view was scrolled instead (wheel,
--- CTRL-E, CTRL-D, zt) the cursor moves below it. Getting shorter only uncovers rows.
function TV:update_sticky()
	local win = self.win
	if not (win and api.nvim_win_is_valid(win)) or not self.rows or #self.rows == 0 then
		self._last_top, self._last_edge, self._last_cur = nil, nil, nil
		if api.nvim_buf_is_valid(self.buf) then
			self:_set_pad(0)
		end
		return self:close_sticky()
	end
	-- rows of text: nvim_win_get_height counts the winbar ("[1] Files (N)") too, which
	-- let the list scroll one row past its end (and jump back on the next k)
	local height = vim.fn.getwininfo(win)[1].height
	if not self:_has_dirs() or height < 2 then
		self._last_top, self._last_edge, self._last_cur = nil, nil, nil
		self:_set_pad(0)
		return self:close_sticky()
	end
	local width = api.nvim_win_get_width(win)
	local count = api.nvim_buf_line_count(self.buf)
	local cap = height - 1 -- the cursor needs a row below the header
	local function needed(row)
		local parts = self:_sticky_parts(self.rows[row])
		local layout = parts and M.path_layout(parts, width, cap) or { lines = {}, hls = {}, segs = {} }
		return math.max(1, #layout.lines), layout
	end
	-- the blank rows above row 1 shown now (at the top of the list)
	local function fill()
		local v = api.nvim_win_call(win, vim.fn.winsaveview)
		return v.topline == 1 and v.topfill or 0
	end
	local top = self:_clamp_scroll(win, vim.fn.line("w0", win), height)
	local e = self:_edge(win)
	local cur = api.nvim_win_get_cursor(win)[1]
	local h = needed(cur)
	-- as many blank rows above row 1 as the header needs, and never fewer than are shown
	-- (dropping shown ones would move the first rows up)
	self:_set_pad(math.max(h, fill()))
	local last_top, last_e, last_cur = self._last_top, self._last_edge, self._last_cur
	-- the first row moved down without the cursor, or dragging it along (wheel, CTRL-E,
	-- CTRL-D, zt). Anything else keeps the cursor: it moved itself, a resize, or the
	-- blank rows above row 1 were hidden by a restored view (they are shown again)
	local view_scroll = last_top ~= nil and top > last_top and (cur == last_cur or (last_cur or 0) < top)
	-- arrived at the top of the list (gg, a restored view, the first render): show the
	-- blank rows the header needs above row 1, so it hides none of the first rows.
	-- Scrolling down into them (CTRL-E, the wheel) is left as it is.
	if (last_e == nil or e < last_e) and e <= 1 and e > 1 - h then
		self:_set_edge(win, 1 - h)
		e = self:_edge(win)
	end
	for _ = 1, 6 do
		if cur >= e + h then
			break
		end
		if view_scroll and e + h <= count then
			cur = e + h
			api.nvim_win_set_cursor(win, { cur, 0 })
			h = needed(cur) -- that row's path may need more rows
			self:_set_pad(math.max(h, fill()))
		else
			self:_set_edge(win, cur - h)
			e = self:_edge(win)
		end
	end
	local shown = fill()
	self:_set_pad(math.max(h, shown))
	self._last_top, self._last_edge, self._last_cur = vim.fn.line("w0", win), e, cur
	-- at the top of the list the header covers every blank row shown above row 1: one it
	-- got shorter over keeps a blank header row instead of the list moving up
	local rows = math.max(h, shown)
	local _, layout = needed(cur)
	for i = #layout.lines + 1, rows do
		layout.lines[i], layout.hls[i], layout.segs[i] = " ", {}, {}
	end
	local lines = layout.lines
	self._sticky_segs = layout.segs
	if not (self.sticky_buf and api.nvim_buf_is_valid(self.sticky_buf)) then
		self.sticky_buf = util.scratch()
		vim.bo[self.sticky_buf].bufhidden = "hide"
	end
	util.set_lines(self.sticky_buf, lines)
	api.nvim_buf_clear_namespace(self.sticky_buf, sticky_ns, 0, -1)
	for i, rowhl in ipairs(layout.hls) do
		api.nvim_buf_set_extmark(self.sticky_buf, sticky_ns, i - 1, 0, {
			end_row = i,
			end_col = 0,
			hl_group = i == #lines and "DiffViewStickySeparator" or "DiffViewSticky",
			hl_eol = true,
			priority = 50,
		})
		for _, h in ipairs(rowhl) do
			pcall(api.nvim_buf_set_extmark, self.sticky_buf, sticky_ns, i - 1, h[1], {
				end_col = h[2],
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
		vim.wo[self.sticky_win].wrap = false
	end
end

--- Folder under header row `k` at window column `col` (1-based; nil: the deepest
--- folder on that row), or nil when the header has no row `k`.
function TV:_sticky_hit(k, col)
	local segs = self._sticky_segs and self._sticky_segs[k]
	if not segs or #segs == 0 then
		return nil
	end
	if not col then
		return segs[#segs][3]
	end
	local c = col - 1
	local hit = segs[1][3]
	for _, s in ipairs(segs) do
		if c >= s[1] then
			hit = s[3] -- the name under the column, or the last one before it
		end
	end
	return hit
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
--- sticky header float: a click on it maps to the folder name at window column `col`
--- (1-based; nil: the deepest folder on that header row), and a click on its blank
--- part does nothing. `row`: the clicked row of the window's text area (1-based);
--- nil: worked out from `line`.
---@param line integer
---@param col? integer
---@param row? integer
function TV:click(line, col, row)
	local win = self.win
	if not (win and api.nvim_win_is_valid(win)) then
		return
	end
	row = row or (line - self:_edge(win) + 1)
	local idx
	local header = self.sticky_win and api.nvim_win_is_valid(self.sticky_win) and self._sticky_segs
	if header and row >= 1 and row <= #header then
		idx = self:_sticky_hit(row, col)
		if not idx then
			return
		end
	elseif line >= 1 then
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
		local edge = self:_edge(win)
		self:render(keep)
		-- the rows above stay put: no jump to bring the cursor row into view (unless
		-- it is a folder from the header, scrolled out above: then just below it)
		local keep_row = self.row_of[keep]
		if keep_row then
			self:_set_edge(win, math.min(edge, keep_row - 1))
			self:update_sticky() -- brings the folder out below the header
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

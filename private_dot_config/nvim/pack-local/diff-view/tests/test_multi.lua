-- Multi view, connector and scroll-sync tests:
-- nvim --clean --headless -l pack-local/diff-view/tests/test_multi.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api

require("diff_view.highlights").setup()
local multi = require("diff_view.multi")
local connector = require("diff_view.connector")
local scrollsync = require("diff_view.scrollsync")
local config = require("diff_view.config")
vim.o.scrolloff = 0

local function layout()
	vim.cmd("only")
	local right = api.nvim_get_current_win()
	vim.cmd("leftabove vsplit")
	local gutter = api.nvim_get_current_win()
	vim.cmd("leftabove vsplit")
	local left = api.nvim_get_current_win()
	api.nvim_win_set_width(gutter, 5)
	return left, gutter, right
end

local function line_marks(buf, group)
	local rows = {}
	for _, m in ipairs(api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
		if m[4].line_hl_group == group then
			rows[#rows + 1] = m[2] + 1
		end
	end
	table.sort(rows)
	return rows
end

----------------------------------------------------------------------------------------
H.test("scrollsync.map", function()
	local blocks = { { 3, 2, 3, 0 }, { 10, 0, 10, 4 } }
	local m = scrollsync.map
	H.check("before the first block: identity", m(blocks, 1) == 1 and m(blocks, 2.5) == 2.5)
	H.check("inside a deletion the other side stays at the boundary", m(blocks, 3) == 4 and m(blocks, 4.5) == 4)
	H.check("after a deletion: constant offset", m(blocks, 5) == 4 and m(blocks, 10.5) == 9.5)
	H.check("after an insertion: offset grows", m(blocks, 11) == 14)
	H.check("right side inside an insertion maps to the boundary", m(blocks, 11.5, true) == 11)
	H.check("right -> left constant offset", m(blocks, 4, true) == 5)
	local prop = { { 5, 4, 5, 8 } }
	H.check("proportional inside a changed block", m(prop, 7) == 9 and m(prop, 7, true) == 6)
	H.check("map_line clamps", scrollsync.map_line(blocks, 100, false, 50) == 50)
end)

H.test("connector raster: S-curve band with half blocks", function()
	local rows = connector.raster({ { 3, 2, 3, 0, kind = "delete" } }, { width = 5, height = 10, ltop = 1, rtop = 1, loff = 0, roff = 0 })
	local function cell(r, c)
		local x = rows[r][c]
		if not x then
			return " "
		end
		if x.upper and x.lower then
			return "█"
		end
		return x.upper and "▀" or (x.lower and "▄" or " ")
	end
	H.check("left edge full height", cell(2, 0) == "█" and cell(3, 0) == "█" and cell(1, 0) == " " and cell(4, 0) == " ")
	H.check("right edge thin at the boundary", cell(2, 4) == "▄" and cell(3, 4) == "▀")
	H.check("delete kind", rows[2][0].upper == "delete")
	local lines = connector._render_rows(rows, 5, 10)
	H.check("rendered rows", #lines == 10 and lines[3]:sub(1, 3) == "█")
	-- blocks entirely above / below the view are skipped
	local far = connector.raster({ { 1, 1, 1, 1 }, { 500, 2, 500, 2 } }, { width = 5, height = 10, ltop = 100, rtop = 100, loff = 0, roff = 0 })
	local any = false
	for r = 0, 9 do
		if next(far[r]) then
			any = true
		end
	end
	H.check("off-screen blocks not drawn", not any)
end)

----------------------------------------------------------------------------------------
local function texts(n, edit)
	local old, new = {}, {}
	for i = 1, n do
		old[i] = ("local value_%d = %d -- %s"):format(i, i, string.rep("x", 60))
	end
	for i = 1, n do
		if edit(i, old[i], new) == nil then
			new[#new + 1] = old[i]
		end
	end
	return old, new
end

H.test("multi view: panes, marks, connector, navigation, cleanup", function()
	local left, gutter, right = layout()
	local old, new = texts(200, function(i, line, new)
		if i == 50 then
			for k = 1, 20 do
				new[#new + 1] = ("local inserted_%d = %d"):format(k, k)
			end
			new[#new + 1] = line
			return true
		elseif i >= 120 and i < 130 then
			return true
		elseif i == 160 then
			new[#new + 1] = line:gsub("160", "999")
			return true
		end
	end)
	local v = multi.open({
		left_win = left,
		gutter_win = gutter,
		right_win = right,
		old = { lines = old, ft = "lua", label = "a:x.lua" },
		new = { lines = new, ft = "lua", label = "b:x.lua" },
		opts = config.options,
	})
	local lb, rb = api.nvim_win_get_buf(left), api.nvim_win_get_buf(right)
	H.check("left shows the old text", vim.deep_equal(api.nvim_buf_get_lines(lb, 0, -1, false), old))
	H.check("right shows the new text", vim.deep_equal(api.nvim_buf_get_lines(rb, 0, -1, false), new))
	H.check("historical right pane is read-only", vim.bo[rb].modifiable == false and vim.wo[right].winfixbuf)
	H.check("left pane read-only + winfixbuf", vim.bo[lb].modifiable == false and vim.wo[left].winfixbuf)
	H.check("panes nowrap", not vim.wo[left].wrap and not vim.wo[right].wrap)
	H.check("hunks", #v.result.hunks == 3, v.result.hunks)
	H.check("gutter buffer filled to the window height", #api.nvim_buf_get_lines(api.nvim_win_get_buf(gutter), 0, -1, false) == api.nvim_win_get_height(gutter))

	-- navigation from the right pane
	api.nvim_set_current_win(right)
	api.nvim_win_set_cursor(right, { 1, 0 })
	H.check("next change -> insertion", v:next_change() and api.nvim_win_get_cursor(right)[1] == 50)
	H.check("other pane follows to its block", api.nvim_win_get_cursor(left)[1] == 50)
	local adds = line_marks(rb, "DiffViewAdd")
	H.check("inserted lines marked green near the view", adds[1] == 50 and #adds >= 20, adds)
	local conn = table.concat(api.nvim_buf_get_lines(api.nvim_win_get_buf(gutter), 0, -1, false))
	H.check("connector draws the visible block", conn:find("█") ~= nil)
	H.check("next change -> deletion", v:next_change() and api.nvim_win_get_cursor(right)[1] == 140)
	local dels = line_marks(lb, "DiffViewDelete")
	H.check("deleted lines marked red on the left", vim.tbl_contains(dels, 120) and vim.tbl_contains(dels, 129), dels)
	H.check("next change -> changed line", v:next_change() and api.nvim_win_get_cursor(right)[1] == 170)
	H.check("no more changes", v:next_change() == false)
	H.check("prev change", v:prev_change() and api.nvim_win_get_cursor(right)[1] == 140)
	local word = false
	for _, m in ipairs(api.nvim_buf_get_extmarks(lb, -1, 0, -1, { details = true })) do
		if m[4].hl_group == "DiffViewDeleteText" then
			word = true
		end
	end
	v:next_change()
	for _, m in ipairs(api.nvim_buf_get_extmarks(lb, -1, 0, -1, { details = true })) do
		if m[4].hl_group == "DiffViewDeleteText" then
			word = true
		end
	end
	H.check("word ranges on the changed line", word)

	-- scroll sync: scroll the left pane, the right follows
	local h = api.nvim_win_get_height(left)
	api.nvim_win_call(left, function()
		vim.fn.winrestview({ topline = 100, lnum = 100 })
	end)
	scrollsync._on_scrolled({ left })
	local expect = math.floor(scrollsync.map(v.blocks, 100 + h / 2, false) - api.nvim_win_get_height(right) / 2 + 0.5)
	H.check("right topline follows the left", vim.fn.line("w0", right) == expect, { vim.fn.line("w0", right), expect })
	local before = vim.fn.line("w0", left)
	scrollsync._on_scrolled({ right, left })
	H.check("no echo back to the source", vim.fn.line("w0", left) == before)
	api.nvim_win_call(left, function()
		vim.fn.winrestview({ leftcol = 7 })
	end)
	scrollsync._on_scrolled({ left })
	H.check("horizontal scroll mirrored", api.nvim_win_call(right, vim.fn.winsaveview).leftcol == 7)

	-- mirrored cursor line
	api.nvim_set_current_win(left)
	api.nvim_win_set_cursor(left, { 135, 0 })
	v:mirror()
	local mirror
	for _, m in ipairs(api.nvim_buf_get_extmarks(rb, v.ns_mirror, 0, -1, { details = true })) do
		mirror = m[2] + 1
	end
	H.check("cursor line mirrored on the other side", mirror == 135 + 20 - 10, mirror)
	H.check("cursor_line maps the left cursor to the new side", v:cursor_line() == 145)

	-- cleanup
	local group = v.group
	v:close()
	H.check("close: windows kept", api.nvim_win_is_valid(left) and api.nvim_win_is_valid(right) and api.nvim_win_is_valid(gutter))
	H.check("close: scratch buffers wiped", not api.nvim_buf_is_valid(lb) and not api.nvim_buf_is_valid(rb))
	H.check("close: augroup removed", not pcall(api.nvim_get_autocmds, { group = group }))
	H.check("close: scroll-sync instance removed", next(scrollsync._instances) == nil)
end)

H.test("multi view: editable right pane", function()
	local left, gutter, right = layout()
	local buf = api.nvim_create_buf(true, false)
	api.nvim_buf_set_lines(buf, 0, -1, false, { "a", "B", "c" })
	local results = 0
	local v = multi.open({
		left_win = left,
		gutter_win = gutter,
		right_win = right,
		old = { lines = { "a", "b", "c" }, ft = "text", label = "old" },
		new = { buf = buf },
		opts = config.options,
		on_diff = function()
			results = results + 1
		end,
	})
	H.check("right pane is the real buffer", api.nvim_win_get_buf(right) == buf and vim.bo[buf].modifiable)
	H.check("real buffer pane is not winfixbuf", not vim.wo[right].winfixbuf)
	api.nvim_buf_set_lines(buf, 2, 3, false, { "C" })
	H.wait(config.options.edit_debounce_ms + 400, function()
		return results >= 2
	end)
	H.check("edit re-diffs", results >= 2 and #v.result.hunks >= 1)
	H.check("buffers()", vim.deep_equal(v:buffers(), { api.nvim_win_get_buf(left), buf }))
	v:close()
	H.check("real buffer survives close", api.nvim_buf_is_valid(buf) and api.nvim_buf_get_lines(buf, 2, 3, false)[1] == "C")
end)

H.test("multi view: markdown soft-wraps; bands and synced scrolling follow wrapped rows", function()
	local left, gutter, right = layout()
	local saved = {}
	for _, w in ipairs({ left, right }) do
		vim.wo[w].list = true
		saved[w] = { vim.wo[w].wrap, vim.wo[w].linebreak, vim.wo[w].breakindent, vim.wo[w].list }
	end
	local long = ("word "):rep(30)
	local old, new = {}, {}
	for i = 1, 150 do
		old[i] = (i % 3 == 0) and (long .. i) or ("line " .. i)
	end
	for i = 1, 150 do
		if i == 31 then
			for k = 1, 3 do
				new[#new + 1] = "inserted " .. k
			end
		end
		if i == 60 then
			new[#new + 1] = (old[i]:gsub("word", "WORD", 3))
		elseif i ~= 45 and i ~= 46 then
			new[#new + 1] = old[i]
		end
	end
	local v = multi.open({
		left_win = left,
		gutter_win = gutter,
		right_win = right,
		old = { lines = old, ft = "markdown", label = "a:x.md" },
		new = { lines = new, ft = "markdown", label = "b:x.md" },
		opts = config.options,
	})
	for _, w in ipairs({ left, right }) do
		H.check("soft wrap", vim.wo[w].wrap and vim.wo[w].linebreak and vim.wo[w].breakindent and not vim.wo[w].list)
		H.check("marked so the layout keeps it", vim.w[w].diff_view_soft_wrap == true)
	end
	H.check("long lines take several rows", api.nvim_win_text_height(left, { start_row = 2, end_row = 2 }).all > 1)

	-- screen rows from the top of `win` (topline `top`) to the top of `line`
	local function rows_to(win, top, line)
		if line <= top then
			return line - top
		end
		return api.nvim_win_text_height(win, { start_row = top - 1, end_row = line - 2 }).all
	end
	local function expect_ends(win, top, off, start, count)
		if count > 0 then
			return rows_to(win, top, start) + off, rows_to(win, top, start + count) + off
		end
		local b = rows_to(win, top, start + 1) + off
		return b, b
	end
	local function check_bands(what)
		local view = v.conn:view()
		H.check(what .. ": row functions for wrapped panes", type(view.lrow) == "function" and type(view.rrow) == "function")
		local rib = connector.ribbons(v.blocks, view)
		-- ribbons keep block order from the first visible block; ends inside the window
		-- are exact (past it a line counts one row)
		local first
		for i, b in ipairs(v.blocks) do
			local _, lb = expect_ends(left, view.ltop, view.loff, b[1], b[2])
			local _, rb = expect_ends(right, view.rtop, view.roff, b[3], b[4])
			if not first and math.max(lb, rb) > -1 then
				first = i
			end
		end
		local H_ = view.height
		local ok, n = #rib > 0, 0
		for k, r in ipairs(rib) do
			local b = v.blocks[first + k - 1]
			local lt, lb = expect_ends(left, view.ltop, view.loff, b[1], b[2])
			local rt, rb = expect_ends(right, view.rtop, view.roff, b[3], b[4])
			for _, pair in ipairs({ { lt, r.lt }, { lb, r.lb }, { rt, r.rt }, { rb, r.rb } }) do
				if pair[1] <= H_ then
					n = n + 1
					ok = ok and pair[1] == pair[2]
				end
			end
		end
		H.check(what .. ": visible bands at their lines' wrapped rows", ok and n > 0, { rib = rib, blocks = v.blocks, first = first, ltop = view.ltop, rtop = view.rtop })
	end

	local function level(src, dst, what)
		local count = { [left] = #old, [right] = #new }
		local sv = api.nvim_win_call(src, vim.fn.winsaveview)
		local dv = api.nvim_win_call(dst, vim.fn.winsaveview)
		local hs, hd = api.nvim_win_get_height(src), api.nvim_win_get_height(dst)
		local ms = scrollsync._line_at_rows(src, sv, hs / 2, count[src])
		local want = scrollsync.map(v.blocks, ms, src == right)
		-- rows from the top of dst to the mapped position
		local l = math.floor(want)
		local h = api.nvim_win_text_height(dst, { start_row = l - 1, end_row = l - 1 }).all
		local at = rows_to(dst, dv.topline, l) + (want - l) * h
		local longest = api.nvim_win_text_height(dst, { start_row = 2, end_row = 2 }).all
		H.check(what .. ": the mapped middle line is level (within half a long line)", math.abs(at - hd / 2) <= longest / 2 + 1, { at = at, mid = hd / 2, top = dv.topline, want = want })
	end

	api.nvim_win_call(left, function()
		vim.fn.winrestview({ topline = 25, lnum = 25 })
	end)
	scrollsync._on_scrolled({ left })
	level(left, right, "left scrolled")
	H.check("other pane moved", vim.fn.line("w0", right) > 1)
	check_bands("left scrolled")
	api.nvim_win_call(right, function()
		vim.fn.winrestview({ topline = 50, lnum = 50 })
	end)
	scrollsync._on_scrolled({ right })
	level(right, left, "right scrolled")
	check_bands("right scrolled")
	local before = vim.fn.line("w0", right)
	scrollsync._on_scrolled({ left, right })
	H.check("no echo back to the source", vim.fn.line("w0", right) == before)
	local cur = api.nvim_win_get_cursor(left)[1]
	local top = vim.fn.line("w0", left)
	H.check("the other pane's cursor kept in its view", cur >= top and cur <= vim.fn.line("w$", left), { cur, top, vim.fn.line("w$", left) })

	v:close()
	for _, w in ipairs({ left, right }) do
		local now = { vim.wo[w].wrap, vim.wo[w].linebreak, vim.wo[w].breakindent, vim.wo[w].list }
		H.check("close: options back", vim.deep_equal(now, saved[w]), { now, saved[w] })
		H.check("close: mark cleared", vim.w[w].diff_view_soft_wrap == nil)
	end
end)

H.test("scrollsync: chained instances share a window without ping-pong", function()
	vim.cmd("only")
	local function mkbuf(n)
		local b = api.nvim_create_buf(false, true)
		local l = {}
		for i = 1, n do
			l[i] = "line " .. i
		end
		api.nvim_buf_set_lines(b, 0, -1, false, l)
		return b
	end
	local c = api.nvim_get_current_win()
	api.nvim_win_set_buf(c, mkbuf(300))
	vim.cmd("leftabove vsplit")
	local b = api.nvim_get_current_win()
	api.nvim_win_set_buf(b, mkbuf(300))
	vim.cmd("leftabove vsplit")
	local a = api.nvim_get_current_win()
	api.nvim_win_set_buf(a, mkbuf(300))
	-- result (b) <-> ours (a): 10 extra lines in ours at 50; result <-> theirs (c): identity
	local s1 = scrollsync.new({ left_win = a, right_win = b, blocks = { { 49, 10, 48, 0 } } })
	local s2 = scrollsync.new({ left_win = b, right_win = c, blocks = {} })
	api.nvim_win_call(a, function()
		vim.fn.winrestview({ topline = 120, lnum = 120 })
	end)
	scrollsync._on_scrolled({ a })
	local tb, tc = vim.fn.line("w0", b), vim.fn.line("w0", c)
	H.check("middle pane follows", tb == 110, tb)
	H.check("third pane follows through the chain", tc == tb, { tb, tc })
	scrollsync._on_scrolled({ b, c })
	H.check("no ping-pong", vim.fn.line("w0", a) == 120 and vim.fn.line("w0", b) == tb)
	s1:close()
	s2:close()
	H.check("instances cleared", next(scrollsync._instances) == nil)
end)

H.finish("multi")

-- Single view tests: nvim --clean --headless -l pack-local/diff-view/tests/test_single.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api

require("diff_view.highlights").setup()
local single = require("diff_view.single")
local config = require("diff_view.config")
vim.o.number = true
vim.o.wrap = false
vim.o.scrolloff = 0

local function marks(buf, ns)
	return api.nvim_buf_get_extmarks(buf, ns or -1, 0, -1, { details = true })
end

local function virt_marks(buf)
	local out = {}
	for _, m in ipairs(marks(buf)) do
		if m[4].virt_lines then
			out[#out + 1] = { row = m[2], n = #m[4].virt_lines, above = m[4].virt_lines_above, lines = m[4].virt_lines }
		end
	end
	table.sort(out, function(a, b)
		return a.row < b.row or (a.row == b.row and (a.above and 0 or 1) < (b.above and 0 or 1))
	end)
	return out
end

--- Text of a virtual line without the number prefix and padding.
local function virt_text(vl)
	local parts = {}
	for i, chunk in ipairs(vl) do
		if not (i == 1 and chunk[2] == "DiffViewDeleteNr") then
			parts[#parts + 1] = chunk[1]
		end
	end
	return vim.trim(table.concat(parts))
end

local function real_buf(lines)
	local buf = api.nvim_create_buf(true, false)
	api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modified = false
	return buf
end

local OLD = { "top1", "top2", "keep1", "keep2 x = 1", "keep3", "mid", "keep4", "end1" }
local NEW = { "keep1", "keep2 x = 2", "keep3", "keep4" }

----------------------------------------------------------------------------------------
H.test("compose: unified rows and row maps", function()
	local c = single.compose(OLD, NEW, { { 1, 2, 0, 0 }, { 4, 1, 2, 1 }, { 6, 1, 3, 0 }, { 8, 1, 4, 0 } })
	H.check("compose lines", vim.deep_equal(c.lines, { "top1", "top2", "keep1", "keep2 x = 1", "keep2 x = 2", "keep3", "mid", "keep4", "end1" }), c.lines)
	H.check("compose sides", vim.deep_equal(c.side, { 1, 1, 0, 1, 2, 0, 1, 0, 1 }), c.side)
	H.check("compose old numbers on deleted rows", c.old[1] == 1 and c.old[4] == 4 and c.old[7] == 6 and c.old[9] == 8)
	H.check("compose new numbers", c.new[3] == 1 and c.new[5] == 2 and c.new[8] == 4 and c.new[1] == nil)
	H.check("compose starts", vim.deep_equal(c.starts, { 1, 4, 7, 9 }), c.starts)
	H.check("compose near (deleted rows map to a new line)", c.near[1] == 1 and c.near[7] == 4 and c.near[9] == 4, c.near)
end)

----------------------------------------------------------------------------------------
H.test("editable: virtual lines top / middle / bottom and word ranges", function()
	local buf = real_buf(NEW)
	local win = api.nvim_get_current_win()
	local results = 0
	local v = single.open({
		win = win,
		old = { lines = OLD, ft = "lua", label = "HEAD:x.lua" },
		new = { buf = buf },
		opts = config.options,
		on_diff = function()
			results = results + 1
		end,
	})
	H.check("editable shows the real buffer", api.nvim_win_get_buf(win) == buf)
	H.check("on_diff called on open", results == 1)
	local vm = virt_marks(buf)
	H.check("4 virtual blocks", #vm == 4, vm)
	H.check("top deletion above line 1", vm[1].row == 0 and vm[1].above and vm[1].n == 2, vm[1])
	H.check("top deletion text + old number", virt_text(vm[1].lines[1]) == "top1" and vim.trim(vm[1].lines[1][1][1]) == "1", vm[1].lines[1])
	H.check("changed line: old line directly above", vm[2].row == 1 and vm[2].above and virt_text(vm[2].lines[1]) == "keep2 x = 1")
	H.check("middle deletion above keep4", vm[3].row == 3 and vm[3].above and virt_text(vm[3].lines[1]) == "mid")
	H.check("end deletion below the last line", vm[4].row == 3 and not vm[4].above and virt_text(vm[4].lines[1]) == "end1")
	local add, word = 0, nil
	for _, m in ipairs(marks(buf)) do
		if m[4].line_hl_group == "DiffViewAdd" then
			add = add + 1
		end
		if m[4].hl_group == "DiffViewAddText" then
			word = { m[2], m[3], m[4].end_col }
		end
	end
	H.check("one added/changed line", add == 1, add)
	H.check("word range on the changed digit", word and word[1] == 1 and word[2] == 10 and word[3] == 11, word)
	local delword = false
	for _, chunk in ipairs(vm[2].lines[1]) do
		if type(chunk[2]) == "table" and vim.tbl_contains(chunk[2], "DiffViewDeleteText") and chunk[1] == "1" then
			delword = true
		end
	end
	H.check("old side word range on the virtual line", delword)

	-- edit -> debounced re-diff
	api.nvim_buf_set_lines(buf, 3, 4, false, { "keep4 changed" })
	H.check("no re-diff before the debounce", results == 1)
	H.wait(config.options.edit_debounce_ms + 400, function()
		return results >= 2
	end)
	H.check("debounced re-diff after an edit", results == 2, results)
	local found = false
	for _, m in ipairs(marks(buf)) do
		if m[2] == 3 and m[4].line_hl_group == "DiffViewAdd" then
			found = true
		end
	end
	H.check("edited line is now marked added", found)

	-- navigation ends
	api.nvim_win_set_cursor(win, { 1, 0 })
	H.check("next change", v:next_change() and api.nvim_win_get_cursor(win)[1] == 2, api.nvim_win_get_cursor(win))
	H.check("next change 2", v:next_change() and api.nvim_win_get_cursor(win)[1] == 4)
	H.check("no more changes at the end", v:next_change() == false and api.nvim_win_get_cursor(win)[1] == 4)
	H.check("prev change", v:prev_change() and api.nvim_win_get_cursor(win)[1] == 2)
	H.check("prev change to line 1", v:prev_change() and api.nvim_win_get_cursor(win)[1] == 1)
	H.check("no more changes at the start", v:prev_change() == false)

	-- close cleans up, real buffer kept with its edit
	local ns = v.ns
	local group = v.group
	v:close()
	H.check("close: no marks left", #api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}) == 0)
	H.check("close: augroup removed", not pcall(api.nvim_get_autocmds, { group = group }))
	H.check("close: real buffer kept with edits", api.nvim_buf_is_valid(buf) and api.nvim_buf_get_lines(buf, 3, 4, false)[1] == "keep4 changed")
end)

----------------------------------------------------------------------------------------
H.test("editable: overlay over deleted lines", function()
	local buf = real_buf(NEW)
	local win = api.nvim_get_current_win()
	local v = single.open({ win = win, old = { lines = OLD, ft = "lua", label = "old" }, new = { buf = buf }, opts = config.options })
	-- top-of-file block: k from line 1
	api.nvim_win_set_cursor(win, { 1, 0 })
	H.check("key_up enters the top block", v:key_up(1) == true)
	local fwin = api.nvim_get_current_win()
	H.check("overlay is a float", fwin ~= win and api.nvim_win_get_config(fwin).relative == "win")
	H.check("overlay holds the deleted lines", vim.deep_equal(api.nvim_buf_get_lines(0, 0, -1, false), { "top1", "top2" }))
	H.check("cursor on the last deleted line", api.nvim_win_get_cursor(fwin)[1] == 2)
	H.check("overlay height = block rows", api.nvim_win_get_height(fwin) == 2)
	H.check("overlay is read-only", vim.bo.modifiable == false)
	api.nvim_feedkeys("k", "mx", false)
	H.check("k moves inside", api.nvim_get_current_win() == fwin and api.nvim_win_get_cursor(fwin)[1] == 1)
	api.nvim_feedkeys("yy", "mx", false)
	H.check("yank inside the overlay", vim.fn.getreg('"') == "top1\n", vim.fn.getreg('"'))
	api.nvim_feedkeys("k", "mx", false)
	H.check("k before the first line of a top block stays", api.nvim_get_current_win() == fwin)
	api.nvim_feedkeys("x", "mx", false)
	H.check("edit keys are no-ops", api.nvim_buf_get_lines(0, 0, 1, false)[1] == "top1")
	api.nvim_feedkeys("\27", "mx", false)
	H.check("<Esc> returns to the line below", api.nvim_get_current_win() == win and api.nvim_win_get_cursor(win)[1] == 1)
	H.check("overlay closed", not api.nvim_win_is_valid(fwin))

	-- middle block (between keep3 and keep4): j from keep3 lands on its first line
	api.nvim_win_set_cursor(win, { 3, 0 })
	H.check("key_down enters the middle block", v:key_down(1) == true)
	fwin = api.nvim_get_current_win()
	H.check("cursor on the first deleted line", api.nvim_win_get_cursor(fwin)[1] == 1 and api.nvim_get_current_line() == "mid")
	api.nvim_feedkeys("j", "mx", false)
	H.check("j past the last line exits below", api.nvim_get_current_win() == win and api.nvim_win_get_cursor(win)[1] == 4)
	H.check("float gone after exit", not api.nvim_win_is_valid(fwin))
	-- from keep4, k enters the same block at its end, k again exits above
	H.check("key_up from keep4", v:key_up(1) == true)
	fwin = api.nvim_get_current_win()
	api.nvim_feedkeys("k", "mx", false)
	H.check("k before the first line exits above", api.nvim_get_current_win() == win and api.nvim_win_get_cursor(win)[1] == 3)
	-- counts and lines without blocks are left to the caller
	H.check("count > 1 not handled", v:key_up(2) == false)
	api.nvim_win_set_cursor(win, { 3, 0 })
	H.check("no block above keep3", v:key_up(1) == false)
	-- end-of-file block below keep4
	api.nvim_win_set_cursor(win, { 4, 0 })
	H.check("key_down into the end block", v:key_down(1) == true)
	fwin = api.nvim_get_current_win()
	H.check("end block content", api.nvim_get_current_line() == "end1")
	api.nvim_feedkeys("j", "mx", false)
	H.check("j at the end of file stays in the block", api.nvim_get_current_win() == fwin)
	api.nvim_feedkeys("q", "mx", false)
	H.check("q returns to the last real line", api.nvim_get_current_win() == win and api.nvim_win_get_cursor(win)[1] == 4)

	-- overlay position covers the virtual rows of the changed line (above line 2)
	api.nvim_win_set_cursor(win, { 2, 0 })
	vim.cmd("redraw")
	H.check("key_up into the changed line's old text", v:key_up(1) == true)
	fwin = api.nvim_get_current_win()
	local fpos = api.nvim_win_get_position(fwin)[1]
	local line2 = vim.fn.screenpos(win, 2, 1).row - 1
	H.check("overlay sits right above the new line", fpos + api.nvim_win_get_height(fwin) == line2, { fpos, line2 })

	-- leaving the float any other way closes it; close() never leaves floats behind
	api.nvim_set_current_win(win)
	H.wait(200, function()
		return not api.nvim_win_is_valid(fwin)
	end)
	H.check("leaving the float closes it", not api.nvim_win_is_valid(fwin))
	api.nvim_win_set_cursor(win, { 1, 0 })
	v:key_up(1)
	fwin = api.nvim_get_current_win()
	v:close()
	H.check("close() closes an open overlay", not api.nvim_win_is_valid(fwin) and api.nvim_get_current_win() == win)
	local floats = 0
	for _, w in ipairs(api.nvim_list_wins()) do
		if api.nvim_win_get_config(w).relative ~= "" then
			floats = floats + 1
		end
	end
	H.check("no stale floats", floats == 0, floats)
end)

----------------------------------------------------------------------------------------
H.test("editable: entering and leaving deleted lines scrolls like real lines", function()
	vim.cmd("silent! only")
	local old, new = {}, {}
	for i = 1, 60 do
		old[#old + 1] = "line " .. i
		new[#new + 1] = "line " .. i
	end
	for i = 5, 1, -1 do
		table.insert(old, 31, "gone " .. i) -- five deleted lines between line 30 and 31
	end
	local buf = real_buf(new)
	local win = api.nvim_get_current_win()
	local v = single.open({ win = win, old = { lines = old, ft = "", label = "old" }, new = { buf = buf }, opts = config.options })
	local h = api.nvim_win_get_height(win)
	local function view()
		return api.nvim_win_call(win, vim.fn.winsaveview)
	end
	-- j on the bottom row with the block just below the window
	vim.fn.winrestview({ topline = 30 - h + 1, lnum = 30 })
	vim.cmd("redraw")
	local top0 = view().topline
	H.check("j at the bottom enters the block", v:key_down(1) == true)
	local fwin = api.nvim_get_current_win()
	H.check("scrolled only by the block's rows", view().topline == top0 + 5, { top0, view() })
	H.check("block ends at the bottom of the window", api.nvim_win_get_position(fwin)[1] + api.nvim_win_get_height(fwin) == api.nvim_win_get_position(win)[1] + h)
	for _ = 1, 5 do
		api.nvim_feedkeys("j", "mx", false)
	end
	vim.cmd("redraw")
	H.check("j past the block: one more row", api.nvim_get_current_win() == win and view().lnum == 31 and view().topline == top0 + 6, view())
	-- k on the top row with the block just above the window
	vim.fn.winrestview({ topline = 31, topfill = 0, lnum = 31 })
	vim.cmd("redraw")
	H.check("k at the top enters the block", v:key_up(1) == true)
	fwin = api.nvim_get_current_win()
	local vv = view()
	H.check("block revealed at the top, nothing else moved", vv.topline == 31 and vv.topfill == 5, vv)
	H.check("overlay on the first rows", api.nvim_win_get_position(fwin)[1] == api.nvim_win_get_position(win)[1])
	for _ = 1, 5 do
		api.nvim_feedkeys("k", "mx", false)
	end
	vim.cmd("redraw")
	H.check("k past the block: one more row", api.nvim_get_current_win() == win and view().lnum == 30 and view().topline == 30, view())
	-- in the middle of the window nothing scrolls at all
	vim.fn.winrestview({ topline = 20, lnum = 30 })
	vim.cmd("redraw")
	v:key_down(1)
	H.check("visible block: no scroll", api.nvim_win_call(win, vim.fn.winsaveview).topline == 20)
	v:close()
end)

----------------------------------------------------------------------------------------
H.test("read-only: composite buffer, statuscolumn, yank, row map", function()
	local win = api.nvim_get_current_win()
	local before_stc = vim.wo[win].statuscolumn
	local v = single.open({
		win = win,
		old = { lines = OLD, ft = "lua", label = "a:x.lua" },
		new = { lines = NEW, ft = "lua", label = "b:x.lua" },
		opts = config.options,
	})
	local buf = api.nvim_win_get_buf(win)
	H.check("composite rows", vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), { "top1", "top2", "keep1", "keep2 x = 1", "keep2 x = 2", "keep3", "mid", "keep4", "end1" }))
	H.check("composite is read-only", vim.bo[buf].modifiable == false and vim.bo[buf].buftype == "nofile")
	local function stc(lnum)
		return api.nvim_eval_statusline(vim.wo[win].statuscolumn, { winid = win, use_statuscol_lnum = lnum }).str
	end
	H.check("statuscolumn: old number on deleted rows", vim.trim(stc(1)) == "1" and vim.trim(stc(4)) == "4" and vim.trim(stc(7)) == "6")
	H.check("statuscolumn: new number elsewhere", vim.trim(stc(3)) == "1" and vim.trim(stc(5)) == "2" and vim.trim(stc(8)) == "4")
	local dels, adds = 0, 0
	for _, m in ipairs(marks(buf)) do
		if m[4].line_hl_group == "DiffViewDelete" then
			dels = dels + 1
		elseif m[4].line_hl_group == "DiffViewAdd" then
			adds = adds + 1
		end
	end
	H.check("deleted rows red, added rows green", dels == 5 and adds == 1, { dels, adds })
	local syn = false
	for _, m in ipairs(marks(buf)) do
		if m[4].hl_group and m[4].hl_group:sub(1, 1) == "@" then
			syn = true
		end
	end
	H.check("syntax colours from string parsers", syn)
	api.nvim_win_set_cursor(win, { 7, 0 })
	vim.cmd("normal! yy")
	H.check("yank a deleted line", vim.fn.getreg('"') == "mid\n")
	H.check("cursor_line on a deleted row maps to the new side", v:cursor_line() == 4, v:cursor_line())
	v:set_cursor_line(2)
	H.check("set_cursor_line uses new numbers", api.nvim_win_get_cursor(win)[1] == 5)
	api.nvim_win_set_cursor(win, { 1, 0 })
	H.check("next change (composite)", v:next_change() and api.nvim_win_get_cursor(win)[1] == 4)
	v:next_change()
	v:next_change()
	H.check("end of changes (composite)", v:next_change() == false and api.nvim_win_get_cursor(win)[1] == 9)
	v:close()
	H.check("composite scratch wiped", not api.nvim_buf_is_valid(buf))
	H.check("statuscolumn restored", vim.wo[win].statuscolumn == before_stc)
end)

H.test("markdown soft-wraps (editable and read-only); other files keep the window's wrap", function()
	local win = api.nvim_get_current_win()
	local wo = vim.wo[win]
	wo.wrap, wo.linebreak, wo.breakindent, wo.list = false, false, false, true
	local long = ("word "):rep(40) .. "end"
	local buf = real_buf({ "# Title", "kept", "b" })
	vim.bo[buf].filetype = "markdown"
	-- as ftplugin/markdown.lua does: pencil's soft mode on each window showing it
	api.nvim_create_autocmd("BufWinEnter", {
		buffer = buf,
		callback = function()
			vim.opt_local.wrap, vim.opt_local.linebreak, vim.opt_local.list = true, true, false
		end,
	})
	local v = single.open({
		win = win,
		old = { lines = { "# Title", long, "kept", "a" }, ft = "markdown", label = "a:x.md" },
		new = { buf = buf },
		opts = config.options,
	})
	H.check("editable: soft wrap", wo.wrap and wo.linebreak and wo.breakindent and not wo.list)
	H.check("marked so the layout keeps it", vim.w[win].diff_view_soft_wrap == true)
	local split = false
	for _, m in ipairs(virt_marks(buf)) do
		if m.n > 1 then
			split = true
		end
	end
	H.check("drawn wrapped: the long deleted line over several rows", split, virt_marks(buf))
	v:close()
	H.check("close: options back", not wo.wrap and not wo.linebreak and not wo.breakindent and wo.list)
	H.check("close: mark cleared", vim.w[win].diff_view_soft_wrap == nil)
	v = single.open({
		win = win,
		old = { lines = { "# Title", long, "a" }, ft = "markdown", label = "a:x.md" },
		new = { lines = { "# Title", "b" }, ft = "markdown", label = "b:x.md" },
		opts = config.options,
	})
	H.check("read-only (buffer without a filetype): soft wrap from the sides", wo.wrap and wo.linebreak and not wo.list)
	v:close()
	wo.wrap = true
	v = single.open({
		win = win,
		old = { lines = OLD, ft = "lua", label = "a:x.lua" },
		new = { lines = NEW, ft = "lua", label = "b:x.lua" },
		opts = config.options,
	})
	H.check("lua: the window's wrap, no soft wrap", wo.wrap and not wo.linebreak and vim.w[win].diff_view_soft_wrap == nil)
	v:close()
	H.check("lua: wrap not reset on close", wo.wrap)
	wo.wrap = false
end)

H.test("read-only: deleted file", function()
	local win = api.nvim_get_current_win()
	local v = single.open({ win = win, old = { lines = { "a", "b", "c" }, ft = "text", label = "gone" }, new = nil, opts = config.options })
	local buf = api.nvim_win_get_buf(win)
	H.check("deleted file shows old content", vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), { "a", "b", "c" }))
	local reds = 0
	for _, m in ipairs(marks(buf)) do
		if m[4].line_hl_group == "DiffViewDelete" then
			reds = reds + 1
		end
	end
	H.check("all lines red", reds == 3)
	api.nvim_win_set_cursor(win, { 2, 0 })
	H.check("cursor_line = old line for deleted files", v:cursor_line() == 2)
	v:close()
end)

H.test("editable: added file all green, no virtual lines", function()
	local buf = real_buf({ "x", "y" })
	local win = api.nvim_get_current_win()
	local v = single.open({ win = win, old = nil, new = { buf = buf }, opts = config.options })
	local greens = 0
	for _, m in ipairs(marks(buf)) do
		if m[4].line_hl_group == "DiffViewAdd" then
			greens = greens + 1
		end
	end
	H.check("added file all green", greens == 2 and #virt_marks(buf) == 0)
	v:close()
end)

----------------------------------------------------------------------------------------
H.test("large file: only visible marks, cheap scrolling", function()
	local old, new = {}, {}
	for i = 1, 10000 do
		old[i] = ("local v%d = %d"):format(i, i)
		if i % 4 == 0 then
			new[#new + 1] = ("local v%d = %d + 1"):format(i, i)
		elseif i % 7 ~= 0 then
			new[#new + 1] = old[i]
		end
	end
	local buf = real_buf(new)
	local win = api.nvim_get_current_win()
	local t0 = vim.uv.hrtime()
	local v = single.open({ win = win, old = { lines = old, ft = "lua", label = "old" }, new = { buf = buf }, opts = config.options })
	local open_ms = (vim.uv.hrtime() - t0) / 1e6
	local n = #api.nvim_buf_get_extmarks(buf, v.ns, 0, -1, {})
	local h = api.nvim_win_get_height(win)
	H.check(("marks bounded by the visible range (%d marks, window %d rows)"):format(n, h), n < h * 3 * 3, n)
	local total, steps = 0, 0
	for top = 100, 8000, 37 do
		api.nvim_win_call(win, function()
			vim.fn.winrestview({ topline = top, lnum = top })
		end)
		local s = vim.uv.hrtime()
		v:render(false)
		total = total + (vim.uv.hrtime() - s)
		steps = steps + 1
	end
	local per = total / steps / 1e6
	print(("     open %.1f ms (%s backend), %.3f ms per scroll render, %d hunks"):format(open_ms, require("diff_view.engine").backend(), per, #v.result.hunks))
	H.check("scroll render under 5 ms", per < 5, per)
	local n2 = #api.nvim_buf_get_extmarks(buf, v.ns, 0, -1, {})
	H.check("marks still bounded after scrolling", n2 < h * 3 * 3, n2)
	v:close()
end)

H.test("oldhl: exact parse for code, bounded windows for garbage", function()
	local oldhl = require("diff_view.oldhl")
	local code = {}
	for i = 1, 3000 do
		code[i] = ("local v%d = %d -- n"):format(i, i)
	end
	local h = oldhl.new(code, "lua")
	local t = vim.uv.hrtime()
	h:prepare(1500, 1540)
	local ms = (vim.uv.hrtime() - t) / 1e6
	H.check("valid code parsed whole", h:mode() == "full")
	local caps = h:line(1500)
	H.check("captures for a line", #caps >= 3 and caps[1][3]:match("^@keyword"), caps)
	local bad = {}
	for i = 1, 10000 do
		bad[i] = ("line %d value = %d"):format(i, i)
	end
	local g = oldhl.new(bad, "lua")
	t = vim.uv.hrtime()
	g:prepare(5000, 5060)
	local gms = (vim.uv.hrtime() - t) / 1e6
	print(("     oldhl: code %.1f ms (3000 lines), garbage %.1f ms (10000 lines)"):format(ms, gms))
	H.check("garbage text uses windows", g:mode() == "window")
	H.check("garbage text stays fast (< 300 ms)", gms < 300, gms)
	H.check("no parser for unknown filetypes", oldhl.new({ "x" }, "no-such-ft"):mode() == nil)
end)

H.test("merge_edit keeps a valid dirty range", function()
	local diffctl = require("diff_view.diffctl")
	local engine = require("diff_view.engine")
	math.randomseed(7)
	local ok = true
	for _ = 1, 300 do
		local lines = {}
		for i = 1, 30 do
			lines[i] = "l" .. i
		end
		local buf = real_buf(lines)
		local doc = engine.doc()
		doc:set_lines(lines)
		local dirty
		for _ = 1, math.random(1, 5) do
			local n = api.nvim_buf_line_count(buf)
			local f = math.random(0, n - 1)
			local lo = math.min(n, f + math.random(0, 3))
			local repl = {}
			for k = 1, math.random(0, 3) do
				repl[k] = "e" .. math.random(1000)
			end
			api.nvim_buf_set_lines(buf, f, lo, false, repl)
			dirty = diffctl.merge_edit(dirty, f, lo, f + #repl)
		end
		local cur = api.nvim_buf_get_lines(buf, 0, -1, false)
		doc:splice(dirty[1], dirty[2] - dirty[1], api.nvim_buf_get_lines(buf, dirty[1], dirty[3], false))
		local res = engine.diff_lines(cur, cur)
		-- the spliced doc must equal the buffer: diffing it against the buffer gives no hunks
		local d2 = engine.doc()
		d2:set_lines(cur)
		local r = engine.diff(doc, d2)
		if #r.hunks ~= 0 or #res.hunks ~= 0 then
			ok = false
		end
		doc:free()
		d2:free()
		api.nvim_buf_delete(buf, { force = true })
	end
	H.check("300 random edit sequences splice correctly", ok)
end)

H.test("sticky-scroll floats share the pane's window-scoped namespaces", function()
	local diffctl = require("diff_view.diffctl")
	local win = api.nvim_get_current_win()
	local buf = api.nvim_create_buf(false, true)
	local fake = {}
	local saved = package.loaded["sticky_scroll"]
	package.loaded["sticky_scroll"] = {
		floats = function(w)
			return fake[w] or {}
		end,
	}
	local function scope(ns)
		local ok, r = pcall(api.nvim__ns_get, ns)
		return ok and r.wins or {}
	end
	local ns = diffctl.ns_alloc({ win })
	H.check("scoped to the pane", vim.deep_equal(scope(ns), { win }), scope(ns))
	local f = api.nvim_open_win(buf, false, { relative = "win", win = win, row = 0, col = 0, width = 10, height = 1 })
	fake[win] = { f }
	api.nvim_exec_autocmds("User", { pattern = "StickyScrollFloats", data = { win = win } })
	H.check("its sticky float added", vim.deep_equal(scope(ns), { win, f }), scope(ns))
	diffctl.scope(ns, { win })
	H.check("kept when the view re-scopes", vim.deep_equal(scope(ns), { win, f }), scope(ns))
	fake[win] = {}
	api.nvim_win_close(f, true)
	api.nvim_exec_autocmds("User", { pattern = "StickyScrollFloats", data = { win = win } })
	H.check("gone with the float", vim.deep_equal(scope(ns), { win }), scope(ns))
	local other = diffctl.ns_alloc({ win })
	diffctl.ns_free(other)
	fake[win] = { win }
	api.nvim_exec_autocmds("User", { pattern = "StickyScrollFloats", data = { win = win } })
	H.check("a freed namespace is left alone", #scope(other) == 0, scope(other))
	diffctl.ns_free(ns)
	package.loaded["sticky_scroll"] = saved
	api.nvim_buf_delete(buf, { force = true })
end)

H.finish("single")

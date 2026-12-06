-- Conflict parsing, accepts, single and three-pane views.
-- nvim --clean --headless -l pack-local/diff-view/tests/test_conflict.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
require("diff_view.highlights").setup()
local conflict = require("diff_view.conflict")
local opts = vim.tbl_extend("force", require("diff_view.config").options, { edit_debounce_ms = 30 })

local TWO = {
	"top",
	"<<<<<<< HEAD",
	"ours 1",
	"ours 2",
	"=======",
	"theirs 1",
	">>>>>>> feature",
	"middle",
	"<<<<<<< HEAD",
	"o",
	"||||||| base",
	"b",
	"=======",
	"t",
	">>>>>>> feature",
	"bottom",
}

H.test("parse two-way and diff3 blocks", function()
	local b = conflict.parse(TWO)
	H.check("two blocks", #b == 2, #b)
	H.check("block 1 ranges", b[1].start == 2 and b[1].mid == 5 and b[1].finish == 7
		and b[1].ours[1] == 3 and b[1].ours[2] == 4 and b[1].theirs[1] == 6 and b[1].theirs[2] == 6, b[1])
	H.check("labels", b[1].ours_label == "HEAD" and b[1].theirs_label == "feature")
	H.check("block 1 has no base", b[1].base == nil)
	H.check("block 2 base", b[2].base_marker == 11 and b[2].base[1] == 12 and b[2].base[2] == 12
		and b[2].ours[1] == 10 and b[2].ours[2] == 10 and b[2].base_label == "base", b[2])
end)

H.test("broken markers are ignored", function()
	local b = conflict.parse({ "<<<<<<< a", "x", ">>>>>>> b" }) -- no =======
	H.check("finish without mid dropped", #b == 0)
	b = conflict.parse({ "<<<<<<< a", "x", "=======", "y" }) -- no end
	H.check("unterminated dropped", #b == 0)
	b = conflict.parse({ "<<<<<<< a", "x", "<<<<<<< c", "o", "=======", "t", ">>>>>>> d" })
	H.check("second start restarts", #b == 1 and b[1].start == 3 and b[1].ours_label == "c", b)
	b = conflict.parse({ "<<<<<<<< eight", "x", "=======", "y", ">>>>>>> b" })
	H.check("eight markers are not a start", #b == 0)
	b = conflict.parse({ "<<<<<<<", "x", "=======", "y", "=======", "z", ">>>>>>>" })
	H.check("second ======= in theirs is content", #b == 1 and b[1].theirs[1] == 4 and b[1].theirs[2] == 6, b)
	b = conflict.parse({ "<<<<<<< a\r", "x\r", "=======\r", "y\r", ">>>>>>> b\r" })
	H.check("CRLF markers", #b == 1 and b[1].ours_label == "a", b)
	b = conflict.parse({ "<<<<<<< a", "=======", ">>>>>>> b" })
	H.check("empty sections", #b == 1 and b[1].ours[1] > b[1].ours[2] and b[1].theirs[1] > b[1].theirs[2], b)
end)

H.test("has_markers and resolution", function()
	H.check("has markers", conflict.has_markers(TWO))
	H.check("no markers", not conflict.has_markers({ "a", "=======", "b" }))
	local b = conflict.parse(TWO)
	H.check("ours", vim.deep_equal(conflict.resolution(TWO, b[1], "ours"), { "ours 1", "ours 2" }))
	H.check("theirs", vim.deep_equal(conflict.resolution(TWO, b[1], "theirs"), { "theirs 1" }))
	H.check("both", vim.deep_equal(conflict.resolution(TWO, b[1], "both"), { "ours 1", "ours 2", "theirs 1" }))
end)

H.test("build_panes", function()
	local p = conflict.build_panes(TWO)
	H.check("ours pane", vim.deep_equal(p.ours, { "top", "ours 1", "ours 2", "middle", "o", "bottom" }), p.ours)
	H.check("theirs pane", vim.deep_equal(p.theirs, { "top", "theirs 1", "middle", "t", "bottom" }), p.theirs)
	H.check("result pane", vim.deep_equal(p.result, { "top", conflict.PLACEHOLDER, "middle", "b", "bottom" }), p.result)
	H.check("ranges", p.ranges.ours[1][1] == 2 and p.ranges.ours[1][2] == 2 and p.ranges.result[2][1] == 4
		and p.ranges.theirs[2][1] == 4, p.ranges)
end)

H.test("describe non-text conflicts", function()
	local l = conflict.describe({ path = "a\27[31m.bin", status = "DU" })
	H.check("explains", l[1] == "a.bin" and l[3]:find("Deleted by us", 1, true) ~= nil, l)
	l = conflict.describe({ path = "x", status = "UU", binary = true })
	H.check("binary", l[3]:find("^Binary file") ~= nil, l)
end)

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local function fresh_file(name)
	local path = dir .. "/" .. name
	vim.fn.writefile(TWO, path)
	vim.cmd("silent! %bwipeout!")
	vim.cmd("silent! only")
	vim.wo.winfixbuf = false -- windows are reused across cases
	vim.cmd("edit " .. vim.fn.fnameescape(path))
	return path, api.nvim_get_current_buf(), api.nvim_get_current_win()
end

local function marks(buf, nsid)
	return api.nvim_buf_get_extmarks(buf, nsid, 0, -1, { details = true })
end

H.test("single view: highlights, actions line, accepts, undo", function()
	local _, buf, win = fresh_file("single.txt")
	local v = conflict.open_single({ win = win, buf = buf, opts = opts })
	local m = marks(buf, conflict._ns)
	local groups, actions = {}, 0
	for _, x in ipairs(m) do
		if x[4].hl_group then
			groups[x[4].hl_group] = true
		end
		if x[4].virt_lines then
			actions = actions + 1
			H.check("actions text", x[4].virt_lines[1][1][1] == conflict.ACTIONS)
		end
	end
	H.check("ours/theirs/base/marker highlights", groups.DiffViewOurs and groups.DiffViewTheirs and groups.DiffViewBase
		and groups.DiffViewMarker, groups)
	H.check("one actions line per block", actions == 2, actions)
	H.check("unresolved 2", v:unresolved() == 2)

	api.nvim_win_set_cursor(win, { 1, 0 })
	H.check("no block on line 1", v:accept("ours") == false)
	H.check("next change", v:next_change() and api.nvim_win_get_cursor(win)[1] == 2)
	api.nvim_win_set_cursor(win, { 4, 0 })
	H.check("accept ours", v:accept("ours"))
	H.check("buffer after ours", vim.deep_equal(api.nvim_buf_get_lines(buf, 0, 4, false),
		{ "top", "ours 1", "ours 2", "middle" }))
	H.check("next to block 2", v:next_change())
	H.check("accept theirs", v:accept("theirs"))
	H.check("resolved", v:unresolved() == 0 and #marks(buf, conflict._ns) == 0)
	H.check("no more changes", v:next_change() == false and v:prev_change() == false)
	H.check("final text", vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false),
		{ "top", "ours 1", "ours 2", "middle", "t", "bottom" }))
	-- each accept is its own undo step
	vim.cmd("normal! u")
	H.check("undo restores only block 2", v:unresolved() == 1
		and api.nvim_buf_get_lines(buf, 1, 2, false)[1] == "ours 1", api.nvim_buf_get_lines(buf, 0, -1, false))
	vim.cmd("normal! u")
	H.check("second undo restores block 1", #conflict.parse(api.nvim_buf_get_lines(buf, 0, -1, false)) == 2)
	-- accept both
	api.nvim_win_set_cursor(win, { 3, 0 })
	H.check("accept both", v:accept("both"))
	H.check("both text", vim.deep_equal(api.nvim_buf_get_lines(buf, 1, 4, false), { "ours 1", "ours 2", "theirs 1" }))
	v:close()
	H.check("close clears marks", #marks(buf, conflict._ns) == 0)
end)

H.test("single view rescans after edits (debounced)", function()
	local _, buf, win = fresh_file("edit.txt")
	local v = conflict.open_single({ win = win, buf = buf, opts = opts })
	H.check("blocks before", #v.blocks == 2)
	api.nvim_buf_set_lines(buf, 1, 7, false, { "resolved by hand" })
	H.wait(1000, function()
		return #v.blocks == 1
	end)
	H.check("rescanned after edit", #v.blocks == 1, #v.blocks)
	v:close()
end)

local function five_windows()
	vim.cmd("silent! only")
	local ours = api.nvim_get_current_win()
	vim.cmd("rightbelow vsplit")
	local g1 = api.nvim_get_current_win()
	vim.cmd("rightbelow vsplit")
	local res = api.nvim_get_current_win()
	vim.cmd("rightbelow vsplit")
	local g2 = api.nvim_get_current_win()
	vim.cmd("rightbelow vsplit")
	local theirs = api.nvim_get_current_win()
	api.nvim_win_set_width(g1, 5)
	api.nvim_win_set_width(g2, 5)
	return ours, g1, res, g2, theirs
end

H.test("view switch keeps resolutions; three-pane accept and :w", function()
	local path, buf, win = fresh_file("multi.txt")
	local s = conflict.open_single({ win = win, buf = buf, opts = opts })
	api.nvim_win_set_cursor(win, { 3, 0 })
	s:accept("theirs")
	local line_before = s:cursor_line()
	s:close()

	local ours, g1, res, g2, theirs = five_windows()
	local m = conflict.open_multi({ ours_win = ours, gutter1_win = g1, result_win = res, gutter2_win = g2,
		theirs_win = theirs, buf = buf, opts = opts })
	local rb = api.nvim_win_get_buf(res)
	H.check("result keeps resolution", vim.deep_equal(api.nvim_buf_get_lines(rb, 0, -1, false),
		{ "top", "theirs 1", "middle", "b", "bottom" }), api.nvim_buf_get_lines(rb, 0, -1, false))
	H.check("panes read-only", not vim.bo[rb].modifiable and not vim.bo[api.nvim_win_get_buf(ours)].modifiable)
	H.check("ours pane", api.nvim_buf_get_lines(api.nvim_win_get_buf(ours), 0, -1, false)[4] == "o")
	H.check("theirs pane", api.nvim_buf_get_lines(api.nvim_win_get_buf(theirs), 0, -1, false)[4] == "t")
	H.check("buffers()", #m:buffers() == 3)
	H.check("connectors made", m.conn1 ~= nil and m.conn2 ~= nil and m.sync1 ~= nil)
	m:set_cursor_line(line_before)
	H.check("cursor mapped", api.nvim_win_get_cursor(res)[1] == 2, api.nvim_win_get_cursor(res))
	-- accept block 2 with the cursor in the theirs pane
	api.nvim_set_current_win(theirs)
	api.nvim_win_set_cursor(theirs, { 1, 0 })
	H.check("multi next change", m:next_change() and api.nvim_win_get_cursor(theirs)[1] == 4
		and api.nvim_win_get_cursor(ours)[1] == 4, api.nvim_win_get_cursor(theirs))
	H.check("multi accept outside block fails", (function()
		api.nvim_win_set_cursor(theirs, { 1, 0 })
		return m:accept("ours") == false
	end)())
	api.nvim_win_set_cursor(theirs, { 4, 0 })
	H.check("multi accept ours", m:accept("ours"))
	H.check("real buffer resolved", vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false),
		{ "top", "theirs 1", "middle", "o", "bottom" }), api.nvim_buf_get_lines(buf, 0, -1, false))
	H.check("panes re-rendered", vim.deep_equal(api.nvim_buf_get_lines(rb, 0, -1, false),
		{ "top", "theirs 1", "middle", "o", "bottom" }))
	H.check("unresolved 0", m:unresolved() == 0)
	H.check("buffer modified", vim.bo[buf].modified)
	-- :w in a pane writes the real file
	api.nvim_set_current_win(ours)
	vim.cmd("write")
	H.check(":w wrote the real file", vim.deep_equal(vim.fn.readfile(path), { "top", "theirs 1", "middle", "o", "bottom" }),
		vim.fn.readfile(path))
	H.check("real buffer saved", not vim.bo[buf].modified)
	m:close()
	H.check("pane buffers wiped", not api.nvim_buf_is_valid(rb))

	-- and back to single: no blocks left
	vim.cmd("silent! only")
	local w = api.nvim_get_current_win()
	local s2 = conflict.open_single({ win = w, buf = buf, opts = opts })
	H.check("single after multi: resolved", s2:unresolved() == 0)
	s2:close()
end)

H.test("three-pane re-renders when the real buffer changes", function()
	local _, buf = fresh_file("multi2.txt")
	local ours, g1, res, g2, theirs = five_windows()
	local m = conflict.open_multi({ ours_win = ours, gutter1_win = g1, result_win = res, gutter2_win = g2,
		theirs_win = theirs, buf = buf, opts = opts })
	api.nvim_buf_set_lines(buf, 0, 1, false, { "TOP" })
	H.wait(1000, function()
		return api.nvim_buf_get_lines(api.nvim_win_get_buf(res), 0, 1, false)[1] == "TOP"
	end)
	H.check("result follows buffer", api.nvim_buf_get_lines(api.nvim_win_get_buf(res), 0, 1, false)[1] == "TOP")
	m:close()
end)

vim.fn.delete(dir, "rf")
H.finish("conflict")

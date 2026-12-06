-- Image connector renderer: kitty transport, placeholders, detection, ribbon raster and
-- the connector in image mode (no terminal needed; commands go to a capture sink):
-- nvim --clean --headless -l pack-local/diff-view/tests/test_kitty.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api

require("diff_view.highlights").setup()
local kitty = require("diff_view.kitty")
local ribbon = require("diff_view.ribbon")
local connector = require("diff_view.connector")
vim.o.scrolloff = 0

local sent = {}
kitty._set_sink(function(cmds)
	for _, c in ipairs(cmds) do
		sent[#sent + 1] = c
	end
end)
kitty._set_measure(function()
	return { w = 8, h = 16 }
end)

local function cps(s)
	local out, i = {}, 1
	while i <= #s do
		local c = s:byte(i)
		local n = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
		local cp = n == 1 and c or c % (2 ^ (7 - n))
		for k = 1, n - 1 do
			cp = cp * 64 + s:byte(i + k) % 64
		end
		out[#out + 1] = cp
		i = i + n
	end
	return out
end

----------------------------------------------------------------------------------------
H.test("placeholders: U+10EEEE with row and column diacritics", function()
	H.check("utf8 of U+10EEEE", kitty.PLACEHOLDER == "\244\142\187\174")
	local lines = kitty.placeholder_lines(3, 2)
	H.check("one line per row", #lines == 2)
	H.check("display width = columns", vim.fn.strdisplaywidth(lines[1]) == 3 and vim.fn.strdisplaywidth(lines[2]) == 3, lines)
	local first = cps(lines[1])
	H.check("cell 0,0 = placeholder, row 0, col 0", first[1] == 0x10EEEE and first[2] == 0x0305 and first[3] == 0x0305, first)
	H.check("cell 0,1 column diacritic", first[4] == 0x10EEEE and first[5] == 0x0305 and first[6] == 0x030D, first)
	local second = cps(lines[2])
	H.check("row 1 diacritic", second[2] == 0x030D and second[3] == 0x0305, second)
	H.check("too large → nil", kitty.placeholder_lines(kitty.MAX_CELLS + 1, 1) == nil)
	H.check("297 cells supported", kitty.MAX_CELLS == 297)
	H.check("id colour is 24-bit", kitty.id_color(0x123456) == "#123456")
end)

H.test("graphics commands: temp file, inline chunks, tmux wrap, delete", function()
	kitty._reset("kitty", "file")
	local rgba = string.rep("\1\2\3\4", 4)
	local cmds = kitty.transmit_commands(0x200001, rgba, 2, 2, 1, 1, "file")
	H.check("one command for a temp file", #cmds == 1, cmds)
	local keys, payload = cmds[1]:match("^\27_G([^;]*);(.*)\27\\$")
	H.check("virtual placement keys", keys and keys:find("a=T,U=1,i=2097153,f=32,s=2,v=2,c=1,r=1", 1, true) and keys:find("t=t", 1, true), keys)
	local path = payload and vim.base64.decode(payload)
	H.check("temp file name has tty-graphics-protocol", path and path:find("tty-graphics-protocol", 1, true) ~= nil, path)
	H.check("temp file in Neovim's temp dir", path and vim.startswith(path, vim.fn.fnamemodify(vim.fn.tempname(), ":h")), path)
	H.check("temp file holds the pixels", path and H.read(path) == rgba)
	kitty._prune(true)
	H.check("unread temp files are removed", path and vim.uv.fs_stat(path) == nil and #kitty._pending() == 0)

	local big = string.rep("\0", 9000)
	local inline = kitty.transmit_commands(7, big, 50, 45, 5, 3, "direct")
	H.check("inline split in 4096-byte chunks", #inline == math.ceil(#vim.base64.encode(big) / 4096), #inline)
	H.check("first chunk carries the keys and m=1", inline[1]:find("a=T,U=1,i=7", 1, true) and inline[1]:find("t=d,m=1;", 1, true))
	H.check("middle chunk m=1 only", inline[2]:match("^\27_Gm=1;") ~= nil)
	H.check("last chunk m=0", inline[#inline]:match("^\27_Gm=0;") ~= nil)
	local joined = {}
	for _, c in ipairs(inline) do
		joined[#joined + 1] = c:match(";(.*)\27\\$")
	end
	H.check("chunks reassemble the payload", vim.base64.decode(table.concat(joined)) == big)

	H.check("tmux wrap doubles ESC", kitty._tmux_wrap("\27_Ga=d\27\\") == "\27Ptmux;\27\27_Ga=d\27\27\\\27\\")
	sent = {}
	kitty._st.tmux = true
	kitty.transmit(9, rgba, 2, 2, 1, 1)
	kitty.delete({ 9 })
	kitty._st.tmux = false
	H.check("sent wrapped for tmux", #sent == 2 and sent[1]:match("^\27Ptmux;") and sent[2]:match("^\27Ptmux;"), sent)
	H.check("delete frees the image data", sent[2]:find("a=d,d=I,i=9", 1, true) ~= nil, sent[2])
	sent = {}
	kitty.delete({ 9 })
	H.check("ids are deleted once", #sent == 0)
	kitty._prune(true)
end)

H.test("replies", function()
	local r = kitty.parse_reply("\27_Gi=31;OK\27\\")
	H.check("OK reply", r and r.id == 31 and r.ok)
	r = kitty.parse_reply("\27_Gi=31;ENOENT:file not found\27\\")
	H.check("error reply", r and r.id == 31 and not r.ok and r.message:find("ENOENT", 1, true))
	H.check("not a graphics reply", kitty.parse_reply("\27]11;rgb:0/0/0\27\\") == nil)
	H.check("DA1", kitty.is_da1("\27[?62;22;52c") and not kitty.is_da1("\27[?1;2$y"))
end)

H.test("detection: headless has no terminal UI → cells", function()
	kitty._reset("unknown")
	H.check("cells", kitty.resolve() == "cells")
	local _, reason = kitty.status()
	H.check("reason given", reason and reason:find("terminal UI", 1, true), reason)
	H.check(":DiffViewInfo line", kitty.describe():find("block characters", 1, true))
	require("diff_view.config").setup({ connector_renderer = "cells" })
	kitty._reset("unknown")
	kitty.resolve()
	local _, why = kitty.status()
	H.check("forced cells", why and why:find("cells", 1, true), why)
	require("diff_view.config").setup({})
end)

H.test("detection: probe state machine", function()
	-- drive the in-band probe directly with synthetic terminal replies
	local function run(replies)
		kitty._reset("unknown")
		sent = {}
		local result
		local probe_done = false
		-- call the internal probe through resolve with blockers bypassed
		local orig = api.nvim_list_uis
		api.nvim_list_uis = function()
			return { { stdout_tty = true } }
		end
		local tgc = vim.o.termguicolors
		vim.o.termguicolors = true
		local unsub = kitty.on_change("test", function(s)
			result = s
			probe_done = true
		end)
		kitty.resolve()
		api.nvim_list_uis = orig
		vim.o.termguicolors = tgc
		local probe_cmds = vim.deepcopy(sent)
		for _, seq in ipairs(replies) do
			api.nvim_exec_autocmds("TermResponse", { data = { sequence = seq } })
		end
		H.wait(1000, function()
			return probe_done
		end)
		unsub()
		return result, probe_cmds
	end
	local q = kitty._QUERY_ID
	local status, cmds = run({ ("\27_Gi=%d;OK\27\\"):format(q), ("\27_Gi=%d;OK\27\\"):format(q + 1), "\27[?62c" })
	H.check("query, temp-file query and DA1 sent", #cmds == 3 and cmds[1]:find("a=q", 1, true) and cmds[2]:find("t=t", 1, true) and cmds[3] == "\27[c", cmds)
	H.check("OK before DA1 → kitty", status == "kitty")
	local _, _, medium = kitty.status()
	H.check("temp files accepted", medium == "file")
	status = run({ ("\27_Gi=%d;OK\27\\"):format(q), ("\27_Gi=%d;EINVAL:bad\27\\"):format(q + 1), "\27[?62c" })
	_, _, medium = kitty.status()
	H.check("temp files refused → inline", status == "kitty" and medium == "direct")
	status = run({ "\27[?62c" })
	local _, reason = kitty.status()
	H.check("DA1 only → cells", status == "cells" and reason:find("DA1", 1, true), reason)
	kitty._prune(true)
end)

----------------------------------------------------------------------------------------
H.test("ribbon curve: Bézier with control points at 30% / 70%", function()
	local s0 = ribbon.curve(0)
	local s5 = ribbon.curve(0.5)
	local s1 = ribbon.curve(1)
	H.check("ends", math.abs(s0) < 1e-6 and math.abs(s1 - 1) < 1e-6)
	H.check("symmetric midpoint", math.abs(s5 - 0.5) < 1e-6)
	local _, d0 = ribbon.curve(0.001)
	local _, d5 = ribbon.curve(0.5)
	H.check("flat at the edges, steepest in the middle", d0 < 0.1 and d5 > 1.3, { d0, d5 })
	local prev = -1
	local mono = true
	for i = 0, 100 do
		local s = ribbon.curve(i / 100)
		mono = mono and s >= prev - 1e-9
		prev = s
	end
	H.check("monotonic", mono)
end)

H.test("ribbon raster: fill, gradient, anti-aliasing, thin sides", function()
	local pal = {
		change = { fill_l = 0x400000, fill_r = 0x004000, edge_l = 0x800000, edge_r = 0x008000 },
		add = { fill_l = 0x004000, fill_r = 0x004000, edge_l = 0x008000, edge_r = 0x008000 },
	}
	local w, ch = 20, 10
	local out = ribbon.raster({ w = w, h = 60, ch = ch, palette = pal, stroke = 1, ribbons = {
		{ lt = 1, lb = 3, rt = 1, rb = 3, kind = "change" },
	} })
	H.check("RGBA size", #out == w * 60 * 4)
	local r, g, b, a = ribbon.pixel(out, w, 0, 20)
	H.check("left inside: red fill, opaque", a == 255 and r > 0x30 and g < 0x08, { r, g, b, a })
	r, g, b, a = ribbon.pixel(out, w, w - 1, 20)
	H.check("right inside: green fill (gradient)", a == 255 and g > 0x30 and r < 0x08, { r, g, b, a })
	_, _, _, a = ribbon.pixel(out, w, 10, 5)
	H.check("outside: transparent", a == 0)
	_, _, _, a = ribbon.pixel(out, w, 10, 40)
	H.check("below: transparent", a == 0)
	r, g, _, a = ribbon.pixel(out, w, 10, 10)
	H.check("edge line on the top boundary", a > 0 and (r + g) > 0x30, { r, g, a })

	-- a sloped band has partially covered pixels along its edges
	out = ribbon.raster({ w = w, h = 60, ch = ch, palette = pal, stroke = 0.01, ribbons = {
		{ lt = 0.5, lb = 2, rt = 3.3, rb = 5, kind = "change" },
	} })
	local partial = 0
	for y = 0, 59 do
		local _, _, _, aa = ribbon.pixel(out, w, 10, y)
		if aa > 10 and aa < 245 then
			partial = partial + 1
		end
	end
	H.check("anti-aliased edges", partial >= 2 and partial <= 6, partial)

	-- zero-line side tapers to a thin band, never vanishes
	out = ribbon.raster({ w = w, h = 60, ch = ch, palette = pal, ribbons = {
		{ lt = 2, lb = 2, rt = 1, rb = 4, kind = "add" },
	} })
	local col0 = 0
	for y = 0, 59 do
		local _, _, _, aa = ribbon.pixel(out, w, 0, y)
		if aa > 0 then
			col0 = col0 + 1
		end
	end
	local colN = 0
	for y = 0, 59 do
		local _, _, _, aa = ribbon.pixel(out, w, w - 1, y)
		if aa > 0 then
			colN = colN + 1
		end
	end
	H.check("thin at the insertion side", col0 >= 1 and col0 <= 5, col0)
	H.check("full height at the other side", colN >= 30, colN)
	H.check("unknown kinds are skipped", #ribbon.raster({ w = 2, h = 2, ch = 1, palette = {}, ribbons = { { lt = 0, lb = 1, rt = 0, rb = 1, kind = "x" } } }) == 16)
end)

----------------------------------------------------------------------------------------
local function layout()
	vim.cmd("silent! only")
	local right = api.nvim_get_current_win()
	vim.cmd("leftabove vsplit")
	local gutter = api.nvim_get_current_win()
	vim.cmd("leftabove vsplit")
	local left = api.nvim_get_current_win()
	api.nvim_win_set_width(gutter, 5)
	local lines = {}
	for i = 1, 200 do
		lines[i] = "line " .. i
	end
	for _, w in ipairs({ left, right }) do
		local b = api.nvim_create_buf(false, true)
		api.nvim_buf_set_lines(b, 0, -1, false, lines)
		api.nvim_win_set_buf(w, b)
	end
	return left, gutter, right
end

H.test("connector ribbons: rows and visibility", function()
	local view = { width = 5, height = 10, ltop = 1, rtop = 1, loff = 0, roff = 0 }
	local rb = connector.ribbons({ { 3, 2, 3, 0 }, { 6, 0, 6, 3 }, { 50, 1, 50, 1 } }, view)
	H.check("visible blocks only", #rb == 2, rb)
	H.check("rows: start - top", rb[1].lt == 2 and rb[1].lb == 4)
	H.check("zero-line side sits on the boundary", rb[1].rt == 3 and rb[1].rb == 3)
	H.check("kinds", rb[1].kind == "delete" and rb[2].kind == "add")
	rb = connector.ribbons({ { 1, 1, 1, 1 }, { 30, 2, 40, 2 } }, { width = 5, height = 10, ltop = 25, rtop = 35, loff = 0, roff = 0 })
	H.check("scrolled: earlier blocks skipped", #rb == 1 and rb[1].lt == 5 and rb[1].rt == 5, rb)
end)

H.test("connector in image mode", function()
	kitty._reset("kitty", "direct")
	sent = {}
	local left, gutter, right = layout()
	local conn = connector.new({ gutter_win = gutter, left_win = left, right_win = right })
	conn:set_blocks({ { 3, 2, 3, 0 }, { 10, 0, 9, 4 }, { 20, 3, 22, 2 } })
	conn:redraw()
	local lines = conn:lines()
	local h = api.nvim_win_get_height(gutter)
	H.check("gutter holds placeholder lines", #lines == h and lines[1]:find(kitty.PLACEHOLDER, 1, true) == 1, lines[1])
	H.check("width 5 cells", vim.fn.strdisplaywidth(lines[1]) == 5)
	H.check("image transmitted", #sent > 0 and sent[1]:find("a=T,U=1", 1, true) and sent[1]:find(("s=40,v=%d,c=5,r=%d"):format(h * 16, h), 1, true), sent[1])
	local id1 = tonumber(sent[1]:match("i=(%d+)"))
	local marks = api.nvim_buf_get_extmarks(conn.buf, -1, 0, -1, { details = true })
	H.check("one highlight over the grid", #marks == 1, #marks)
	local group = marks[1] and marks[1][4].hl_group
	local fg = group and api.nvim_get_hl(0, { name = group }).fg
	H.check("cells name the image by colour", fg == id1, { fg, id1 })

	sent = {}
	conn:redraw()
	H.check("unchanged view → nothing re-sent", #sent == 0, #sent)

	api.nvim_win_call(left, function()
		vim.fn.winrestview({ topline = 5, lnum = 5 })
	end)
	conn:redraw()
	local id2 = sent[1] and tonumber(sent[1]:match("i=(%d+)"))
	H.check("scroll re-sends into the other id", id2 and id2 ~= id1, { id1, id2 })
	marks = api.nvim_buf_get_extmarks(conn.buf, -1, 0, -1, { details = true })
	fg = api.nvim_get_hl(0, { name = marks[1][4].hl_group }).fg
	H.check("cells switch to the new image", fg == id2)
	api.nvim_win_call(left, function()
		vim.fn.winrestview({ topline = 6, lnum = 6 })
	end)
	sent = {}
	conn:redraw()
	H.check("ids alternate", sent[1] and tonumber(sent[1]:match("i=(%d+)")) == id1)

	sent = {}
	vim.cmd("colorscheme default")
	H.check("colour scheme change re-sends", #sent > 0)
	fg = api.nvim_get_hl(0, { name = "DiffViewConnectorImage" .. id1 }).fg
	H.check("image groups survive :colorscheme", fg == id1, fg)

	-- the terminal stops supporting images → block characters
	kitty._reset("cells")
	sent = {}
	conn:redraw()
	H.check("cells fallback draws blocks", table.concat(conn:lines()):find("█") ~= nil)
	H.check("images deleted on fallback", #sent == 2 and sent[1]:find("a=d,d=I", 1, true), sent)

	kitty._reset("kitty", "direct")
	conn:redraw()
	api.nvim_win_call(left, function()
		vim.fn.winrestview({ topline = 8, lnum = 8 })
	end)
	conn:redraw()
	sent = {}
	conn:close()
	H.check("close deletes both images", #sent == 2 and sent[1]:find("a=d,d=I", 1, true) and sent[2]:find("a=d,d=I", 1, true), sent)
	vim.cmd("silent! only")
end)

H.test("synced scrolling sends one image per step", function()
	-- runs in a child Neovim so WinScrolled fires by itself, with scroll sync and the
	-- connector reacting to the same event as they do in a real session
	local c = H.child()
	c.lua([[
		local kitty = require("diff_view.kitty")
		require("diff_view.highlights").setup()
		vim.o.scrolloff = 0
		_G.sends = 0
		kitty._set_sink(function(cmds)
			for _, s in ipairs(cmds) do
				if s:find("a=T", 1, true) then
					_G.sends = _G.sends + 1
				end
			end
		end)
		kitty._set_measure(function()
			return { w = 8, h = 16 }
		end)
		kitty._reset("kitty", "direct")
		vim.cmd("only")
		local right = vim.api.nvim_get_current_win()
		vim.cmd("leftabove vsplit")
		local gutter = vim.api.nvim_get_current_win()
		vim.cmd("leftabove vsplit")
		local left = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_width(gutter, 5)
		local old, new = {}, {}
		for i = 1, 400 do
			old[#old + 1] = "line " .. i
			if i % 12 == 0 then
				new[#new + 1] = "added " .. i -- an insertion every 12 lines
			elseif i % 12 ~= 6 then
				new[#new + 1] = "line " .. i -- and a deletion in between
			end
		end
		_G.v = require("diff_view.multi").open({
			left_win = left, gutter_win = gutter, right_win = right,
			old = { lines = old, ft = "" }, new = { lines = new, ft = "" },
			opts = require("diff_view.config").options,
		})
		vim.api.nvim_set_current_win(left)
	]])
	H.wait(3000, function()
		return c.lua([[return #(_G.v.blocks or {}) > 0]])
	end)
	local before = c.lua([[return _G.sends]])
	local steps = 12
	for _ = 1, steps do
		c.input("<C-e>")
	end
	local sent_n = c.lua([[return _G.sends]]) - before
	H.check("images were sent while scrolling", sent_n > 0, sent_n)
	H.check("at most one image per scroll step", sent_n <= steps, { sent = sent_n, steps = steps })
	c.stop()
end)

H.test("font size change: the cell size is re-read while focused", function()
	kitty._reset("kitty", "direct")
	H.check("no check without connectors", not kitty._polling())
	local px = { w = 8, h = 16 }
	kitty._set_measure(function()
		return px
	end)
	kitty.cell_size()
	local calls = 0
	local unsubscribe = kitty.on_change("test", function()
		calls = calls + 1
	end)
	kitty._set_poll_ms(30)
	H.check("checking while a connector listens", kitty._polling())
	vim.wait(120)
	H.check("unchanged size → no redraw", calls == 0, calls)
	-- a bigger font that keeps the rows and columns (no VimResized)
	px = { w = 10, h = 20 }
	H.check("changed size → listeners redraw once", H.wait(1000, function()
		return calls == 1
	end) and (vim.wait(100) or true) and calls == 1, calls)
	H.check("new size in use", kitty.cell_size().h == 20)
	api.nvim_exec_autocmds("FocusLost", {})
	H.check("no checks while unfocused", not kitty._polling())
	api.nvim_exec_autocmds("FocusGained", {})
	H.check("checks again when focused", kitty._polling())
	kitty._reset("cells")
	kitty._set_poll_ms(30)
	H.check("no checks with the block-character renderer", not kitty._polling())
	kitty._reset("kitty", "direct")
	kitty._set_poll_ms(30)
	unsubscribe()
	H.check("check stops with the last connector", not kitty._polling())
	kitty._set_poll_ms(1000)
	kitty._set_measure(function()
		return { w = 8, h = 16 }
	end)
end)

H.test("conflict fills use the side colour", function()
	kitty._reset("kitty", "direct")
	local left, gutter, right = layout()
	local conn = connector.new({ gutter_win = gutter, left_win = left, right_win = right, fill = { left = "DiffViewOurs", right = "DiffViewOurs" } })
	local p = conn:_palette()
	local ours = api.nvim_get_hl(0, { name = "DiffViewOurs", link = false }).bg
	H.check("fill = DiffViewOurs bg on both ends", p.change.fill_l == ours and p.change.fill_r == ours and p.add.fill_l == ours)
	H.check("edge is a stronger tint", p.change.edge_l ~= ours)
	conn:close()
	vim.cmd("silent! only")
end)

H.finish("kitty")

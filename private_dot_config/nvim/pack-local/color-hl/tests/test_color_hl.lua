-- Run: nvim --clean --headless -l pack-local/color-hl/tests/test_color_hl.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)

local api = vim.api
local parse = require("color_hl.parse")
local opts = { names = true, RGB = true, RGBA = true, RRGGBB = true }

-- io.write instead of print: redraws below reset the headless message line.
local function print(msg)
	io.stdout:write(msg .. "\n")
end

local failures = 0
local function eq(name, got, want, info)
	if not vim.deep_equal(got, want) then
		failures = failures + 1
		print(("FAIL %s\n  got:  %s\n  want: %s"):format(name, vim.inspect(got), vim.inspect(want)))
		if info ~= nil then
			print("  info: " .. vim.inspect(info))
		end
	else
		print("ok   " .. name)
	end
end

eq("rrggbb", parse.parse_line('bg = "#403B42"', opts), { { 6, 13, "403b42" } })
eq("rgb", parse.parse_line("color: #fff;", opts), { { 7, 11, "ffffff" } })
eq("rgba premultiplied", parse.parse_line("#f008", opts), { { 0, 5, "880000" } })
eq("8 digits not matched (RRGGBBAA off)", parse.parse_line("#ff00ff00", opts), {})
eq("5 digits not matched", parse.parse_line("#12345", opts), {})
eq("preceded by alnum", parse.parse_line("a#fff", opts), {})
eq("followed by alnum", parse.parse_line("#fffg", opts), {})
eq("two colors", parse.parse_line("#000 #ffffff", opts), { { 0, 4, "000000" }, { 5, 12, "ffffff" } })

eq("name lowercase", parse.parse_line("a red box", opts), { { 2, 5, "ff0000" } })
eq("name camelcase", parse.parse_line("LightBlue", opts), { { 0, 9, "add8e6" } })
eq("name uppercase ignored", parse.parse_line("RED", opts), {})
eq("name inside word ignored", parse.parse_line("reddish credit", opts), {})
eq("name after #", parse.parse_line("#red", opts), { { 1, 4, "ff0000" } })
eq("names disabled", parse.parse_line("red", vim.tbl_extend("force", opts, { names = false })), {})

eq("contrast white bg", parse.contrast_fg("ffffff"), "Black")
eq("contrast dark bg", parse.contrast_fg("403b42"), "White")
eq("contrast yellow", parse.contrast_fg("ffff00"), "Black")
eq("contrast blue", parse.contrast_fg("0000ff"), "White")

-- Decoration provider ---------------------------------------------------------
local color_hl = require("color_hl")
color_hl.setup({})

-- Record marks placed in our namespace (the module calls api.nvim_buf_set_extmark at call time).
local marks = {}
local real_set_extmark = api.nvim_buf_set_extmark
local function record(on)
	if on then
		marks = {}
	end
	api.nvim_buf_set_extmark = on
			and function(b, n, row, col, o)
				if n == color_hl._ns then
					marks[#marks + 1] =
						{ row = row, col = col, end_col = o.end_col, hl = o.hl_group, eph = o.ephemeral }
					return 1
				end
				return real_set_extmark(b, n, row, col, o)
			end
		or real_set_extmark
end

-- Count buffer rows read through nvim_buf_get_lines for one buffer.
local rows_read = 0
local real_get_lines = api.nvim_buf_get_lines
local function count_reads(buf)
	if buf then
		rows_read = 0
	end
	api.nvim_buf_get_lines = buf
			and function(b, s, e, strict)
				local lines = real_get_lines(b, s, e, strict)
				if b == buf then
					rows_read = rows_read + #lines
				end
				return lines
			end
		or real_get_lines
end

local buf = api.nvim_get_current_buf()
local lines = {}
for i = 1, 200 do
	lines[i] = (i % 2 == 0) and ("x = '#00ff00' " .. i) or ("plain " .. i)
end
api.nvim_buf_set_lines(buf, 0, -1, false, lines)
vim.bo[buf].filetype = "lua"
eq("attached on FileType", color_hl.is_attached(buf), true)

-- A real redraw only marks rows that are drawn.
record(true)
vim.cmd("redraw!")
record(false)
local top, bot = vim.fn.line("w0"), vim.fn.line("w$")
local visible_colors = 0
for l = top, bot do
	if l % 2 == 0 then
		visible_colors = visible_colors + 1
	end
end
eq("redraw marks only the drawn rows", #marks, visible_colors)
eq("mark details", marks[1], { row = 1, col = 5, end_col = 12, hl = "ColorHl_00ff00", eph = true })
local hl = api.nvim_get_hl(0, { name = "ColorHl_00ff00" })
eq("hl group colors", { hl.bg, hl.fg }, { 0x00ff00, 0x000000 })

-- on_win does no line work; on_range marks the rows it is given.
local win = api.nvim_get_current_win()
count_reads(buf)
eq("on_win enables attached buffer", color_hl._on_win("win", win, buf, 0, 199), true)
eq("on_win reads no lines", rows_read, 0)
record(true)
for row = 10, 19 do
	color_hl._on_range("range", win, buf, row, 0, row + 1, 0)
end
record(false)
count_reads(nil)
eq("marks for 5 color rows out of 10", #marks, 5)
eq("on_range reads only its rows", rows_read, 10)

-- A partial range (horizontal scroll, long line) only marks colors inside it.
api.nvim_buf_set_lines(buf, 0, 1, false, { "#111111 #222222 #333333" })
record(true)
color_hl._on_range("range", win, buf, 0, 9, 0, 14)
record(false)
eq("partial range", #marks == 1 and { marks[1].col, marks[1].end_col }, { 8, 15 })
api.nvim_buf_set_lines(buf, 0, 1, false, { "plain 1" })

-- Long lines are skipped.
api.nvim_buf_set_lines(buf, 2, 3, false, { "#ff0000 " .. string.rep("x", 5000) })
record(true)
color_hl._on_range("range", win, buf, 2, 0, 3, 0)
record(false)
eq("line over max_line_len skipped", #marks, 0)
api.nvim_buf_set_lines(buf, 2, 3, false, { "plain 3" })

-- Rows inside a closed fold are never read or marked.
do
	local fbuf = api.nvim_create_buf(true, false)
	local flines = {}
	for i = 1, 20010 do
		flines[i] = ("color: #%06x;"):format(i * 37)
	end
	api.nvim_buf_set_lines(fbuf, 0, -1, false, flines)
	api.nvim_set_current_buf(fbuf)
	vim.bo[fbuf].filetype = "css"
	vim.wo.foldmethod = "manual"
	vim.cmd("3,20002fold") -- 20000 hidden lines
	count_reads(fbuf)
	record(true)
	vim.cmd("redraw!")
	record(false)
	local drawn = api.nvim_win_get_height(0)
	eq("fold: rows read <= window height", rows_read <= drawn, true)
	eq("fold: marks <= window height", #marks <= drawn and #marks > 0, true)
	local folded = 0
	for _, m in ipairs(marks) do
		if m.row >= 3 and m.row <= 20001 then
			folded = folded + 1
		end
	end
	eq("fold: no marks inside the fold (except its first line)", folded, 0)
	-- Cursor moves around the fold: cost does not depend on the fold size.
	rows_read = 0
	local t0 = vim.uv.hrtime()
	for i = 1, 50 do
		api.nvim_win_set_cursor(0, { i % 2 == 0 and 1 or 20005, 0 })
		vim.cmd("redraw")
	end
	local per_redraw_ms = (vim.uv.hrtime() - t0) / 50 / 1e6
	count_reads(nil)
	eq("fold: cursor moves read only drawn rows", rows_read <= 50 * 4, true)
	eq("fold: redraw cost independent of fold size (< 5 ms)", per_redraw_ms < 5, true)
	api.nvim_set_current_buf(buf)
	api.nvim_buf_delete(fbuf, { force = true })
end

-- Parse cache: shared by buffers, bounded, one shared table for lines without colors.
do
	local parse_calls = 0
	local real_parse = parse.parse_line
	parse.parse_line = function(...)
		parse_calls = parse_calls + 1
		return real_parse(...)
	end
	local text = { "a: #123456;", "b: red;", "nothing here" }
	local b1, b2 = api.nvim_create_buf(true, false), api.nvim_create_buf(true, false)
	record(true) -- ephemeral marks can't be set outside a real redraw
	for _, b in ipairs({ b1, b2 }) do
		api.nvim_buf_set_lines(b, 0, -1, false, text)
		color_hl.attach(b)
		for row = 0, 2 do
			color_hl._on_range("range", win, b, row, 0, row + 1, 0)
		end
	end
	record(false)
	eq("cache shared across buffers (each line parsed once)", parse_calls, 3)
	eq("cache: same marks in both buffers", #marks, 4)
	eq("no-match lines share one table", color_hl._matches_for("plain a") == color_hl._matches_for("plain b"), true)
	for i = 1, 10000 do
		color_hl._matches_for("line " .. i)
	end
	eq("cache bounded", color_hl._cache_size() <= 4096, true, color_hl._cache_size())
	parse.parse_line = real_parse
	api.nvim_buf_delete(b1, { force = true })
	api.nvim_buf_delete(b2, { force = true })
end

--- Number of highlight groups Neovim has defined (ids are allocated sequentially).
local probe_n = 0
local function hl_group_total()
	probe_n = probe_n + 1
	local name = "ColorHlTestProbe" .. probe_n
	api.nvim_set_hl(0, name, {})
	return vim.fn.hlID(name) - probe_n -- discount the probes themselves
end

-- :colorscheme clears our groups; they are redefined on the next redraw without new groups.
-- (The window shows only #00ff00 colors.)
local function colorscheme_roundtrip(label, named)
	local before = hl_group_total()
	vim.cmd.colorscheme("default")
	if named then
		eq(label .. ": :hi clear reset the group", api.nvim_get_hl(0, { name = "ColorHl_00ff00" }).bg, nil)
	end
	record(true)
	vim.cmd("redraw!")
	record(false)
	local wrong = {}
	for _, m in ipairs(marks) do
		local h = api.nvim_get_hl(0, { name = m.hl })
		if h.bg ~= 0x00ff00 or h.fg ~= 0 then
			wrong[#wrong + 1] = m.hl
		end
	end
	eq(label .. ": groups redefined with their colors", #marks > 0 and #wrong == 0, true, wrong)
	if named then
		eq(label .. ": named after the color", marks[1] and marks[1].hl, "ColorHl_00ff00")
	end
	eq(label .. ": no new groups", hl_group_total(), before)
end
api.nvim_set_current_buf(buf)
api.nvim_win_set_cursor(0, { 1, 0 })
colorscheme_roundtrip("colorscheme", true)

-- 50k distinct colors: groups stay capped, every mark shows its own color, no E849.
do
	local cap = color_hl._GROUP_MAX
	local before = hl_group_total()
	local cbuf = api.nvim_create_buf(true, false)
	local clines = { "hot: #abcdef" }
	for i = 1, 50000 do
		clines[#clines + 1] = ("c%d: #%06x"):format(i, i * 37)
	end
	api.nvim_buf_set_lines(cbuf, 0, -1, false, clines)
	local wrong, hot_names = 0, {}
	api.nvim_buf_set_extmark = function(b, n, row, col, o)
		if n == color_hl._ns then
			local want = tonumber(clines[row + 1]:match("#(%x+)"), 16)
			if api.nvim_get_hl(0, { name = o.hl_group }).bg ~= want then
				wrong = wrong + 1
			end
			if row == 0 then
				hot_names[o.hl_group] = true
			end
			return 1
		end
		return real_set_extmark(b, n, row, col, o)
	end
	local ok, err = pcall(function()
		for row = 1, 50000 do
			color_hl._on_range("range", win, cbuf, row, 0, row + 1, 0)
			color_hl._on_range("range", win, cbuf, 0, 0, 1, 0) -- a color that stays on screen
		end
	end)
	api.nvim_buf_set_extmark = real_set_extmark
	eq("50k colors: no error", ok, true, err)
	eq("50k colors: group pool full", color_hl._group_count(), cap)
	eq("50k colors: at most cap new highlight groups", hl_group_total() - before <= cap, true)
	eq("50k colors: every mark has its own color", wrong, 0)
	eq("50k colors: recently used color keeps its group", vim.tbl_keys(hot_names), { "ColorHl_abcdef" })
	eq("50k colors: no E849", (vim.v.errmsg or ""):find("E849") == nil, true)
	api.nvim_buf_delete(cbuf, { force = true })
	-- With the pool full (#00ff00 may now use a reused name), a colorscheme change
	-- still redefines what is drawn and adds no groups.
	api.nvim_set_current_buf(buf)
	colorscheme_roundtrip("colorscheme with full pool")
end

-- Toggle disables the provider.
color_hl.enabled = false
eq("disabled -> on_win false", color_hl._on_win("win", win, buf, 0, 50), false)
record(true)
vim.cmd("redraw!")
record(false)
eq("disabled -> no marks", #marks, 0)
color_hl.enabled = true

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all color-hl tests passed")

-- Time budgets for the hot paths (median of many runs):
-- nvim --clean --headless -l pack-local/scrollbar/tests/test_perf.lua
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local root = vim.fn.fnamemodify(here, ":h")
vim.opt.runtimepath:append(vim.fn.fnamemodify(root, ":h") .. "/core")
vim.opt.runtimepath:append(root)
vim.o.termguicolors = true

local api = vim.api
local uv = vim.uv
local sb = require("scrollbar")
local marks = require("scrollbar.marks")
local image = require("scrollbar.image")
local hl = require("scrollbar.highlights")

local passed, failed = 0, 0
local function median(n, fn)
	local t = {}
	for i = 1, n do
		local s = uv.hrtime()
		fn(i)
		t[i] = (uv.hrtime() - s) / 1e6
	end
	table.sort(t)
	return t[math.ceil(n / 2)]
end
local function budget(name, ms, limit)
	local ok = ms <= limit
	print(("%s %-58s %7.3f ms (budget %g)"):format(ok and "ok  " or "FAIL", name, ms, limit))
	if ok then
		passed = passed + 1
	else
		failed = failed + 1
	end
end

local function make_buf(n, virt_every)
	vim.cmd("enew")
	local buf = api.nvim_get_current_buf()
	local lines = {}
	for i = 1, n do
		lines[i] = ("\t\tlocal value_%d = compute(%d) -- trailing comment text"):format(i, i)
	end
	api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	if virt_every then
		local ns = api.nvim_create_namespace("perf_virt")
		for i = 0, n - 1, virt_every do
			api.nvim_buf_set_extmark(buf, ns, i, 0, { virt_lines = { { { "blame", "Comment" } } }, virt_lines_above = true })
		end
	end
	return buf
end

sb.setup({ renderer = "cells" })
local win = api.nvim_get_current_win()

-- budgets: { nowrap, wrap } in ms
for _, wrap in ipairs({ false, true }) do
	local tag = wrap and "[wrap]  " or "[nowrap]"
	local pick = function(b)
		return b[wrap and 2 or 1]
	end
	vim.o.wrap = wrap

	-- 10k lines, blame lines every 40, 1000 diagnostics, 1000 search matches
	local buf = make_buf(10000, 40)
	vim.wo[win].wrap = wrap
	local dns = api.nvim_create_namespace("perf_diag")
	local diags = {}
	for i = 0, 9999, 10 do
		diags[#diags + 1] = { lnum = i, col = 0, severity = (i % 4) + 1, message = "m" }
	end
	vim.diagnostic.set(dns, buf, diags)
	vim.o.hlsearch = true
	vim.fn.setreg("/", "value_\\d*0\\>")
	vim.cmd("let v:hlsearch = 1")
	marks.update_search(buf, function() end)
	vim.wait(2000, function()
		return #marks.get(buf).search > 0
	end)
	sb.request(win)
	sb._flush()
	assert(sb._bars[win] and sb._bars[win].fwin, "bar shown")

	local top = 1
	budget(
		tag .. " scroll one line (10k lines, 1000 diagnostics, 1000 matches)",
		median(200, function()
			top = top % 9000 + 1
			vim.fn.winrestview({ topline = top, lnum = top })
			sb._render(win)
		end),
		pick({ 0.5, 0.5 })
	)
	budget(
		tag .. " cursor move inside the view",
		median(200, function(i)
			api.nvim_win_set_cursor(win, { top + (i % 10), 0 })
			sb._render(win)
		end),
		pick({ 0.3, 0.5 })
	)
	budget(
		tag .. " jump far (gg / G alternately)",
		median(100, function(i)
			vim.fn.winrestview({ topline = i % 2 == 0 and 1 or 9980, lnum = i % 2 == 0 and 1 or 9990 })
			sb._render(win)
		end),
		pick({ 0.5, 1.0 })
	)
	budget(
		tag .. " marks changed (positions of 2000 marks, 10k lines)",
		median(30, function()
			marks.get(buf).version = marks.get(buf).version + 1
			sb._render(win)
		end),
		pick({ 8, 12 })
	)
	budget(
		tag .. " layout after an edit pause (10k lines, 2000 marks)",
		median(30, function()
			sb._bars[win].dirty = true
			marks.get(buf).version = marks.get(buf).version + 1
			sb._render(win)
		end),
		pick({ 8, 18 })
	)
	budget(
		tag .. " edit hook per keystroke (TextChangedI)",
		median(500, function()
			api.nvim_exec_autocmds("TextChangedI", { buffer = buf })
		end),
		pick({ 0.1, 0.1 })
	)
	vim.diagnostic.reset(dns, buf)

	-- 100k lines: scrolling counts only the rows between the old and new top
	local big = make_buf(100000, 40)
	vim.wo[win].wrap = wrap
	sb.request(win)
	sb._flush()
	top = 50000
	budget(
		tag .. " scroll one line (100k lines)",
		median(200, function()
			top = top + 1
			vim.fn.winrestview({ topline = top, lnum = top })
			sb._render(win)
		end),
		pick({ 0.5, 0.5 })
	)
	budget(
		tag .. " jump far (100k lines)",
		median(50, function(i)
			vim.fn.winrestview({ topline = i % 2 == 0 and 10 or 99000, lnum = i % 2 == 0 and 10 or 99000 })
			sb._render(win)
		end),
		pick({ 0.5, 1.0 })
	)
	budget(
		tag .. " layout after an edit pause (100k lines)",
		median(10, function()
			sb._bars[win].dirty = true
			sb._render(win)
		end),
		pick({ 15, 80 })
	)
	if wrap then
		local cost = sb._bars[win].cost or 0
		print(("     100k wrapped lines: layout %.1f ms -> %s"):format(cost, cost >= 8 and "costly: no idle re-check, 1 s edit pause" or "cheap"))
	end
	vim.fn.setreg("/", "value_\\d*7\\>")
	local done = false
	local s0 = uv.hrtime()
	marks.update_search(big, function()
		done = true
	end)
	local first = (uv.hrtime() - s0) / 1e6
	vim.wait(5000, function()
		return done
	end)
	budget(tag .. (" search: one slice of %d lines (of 100k)"):format(marks.SLICE), first, 12)
	vim.cmd("nohlsearch")
end

-- image raster: a 50-row bar of 10x20 cells with 1000 marks
hl.refresh()
local mlist = {}
for i = 1, 1000 do
	local y = i * 0.97
	mlist[i] = { y, y + 0.5, ({ "error", "warn", "add", "change", "search" })[i % 5 + 1] }
end
if image.available then
	budget(
		"image raster (10x1000 px, 1000 marks)",
		median(50, function()
			image.raster({ w = 10, h = 1000, ch = 20, thumb = { 200, 320 }, marks = mlist, cursor = 250, palette = hl.palette })
		end),
		2.0
	)
	local big_marks = {}
	for i, m in ipairs(mlist) do
		big_marks[i] = { m[1] * 3.2, m[2] * 3.2, m[3] }
	end
	budget(
		"image raster (21x3200 px: 50 rows of 64 px, 1000 marks)",
		median(50, function()
			image.raster({ w = 21, h = 3200, ch = 64, thumb = { 640, 1024 }, marks = big_marks, cursor = 800, palette = hl.palette })
		end),
		2.0
	)
end

print(("scrollbar perf: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end
vim.cmd("qa!")

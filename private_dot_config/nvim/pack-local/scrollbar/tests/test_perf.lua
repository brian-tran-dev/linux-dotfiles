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
local cells = require("scrollbar.cells")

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

-- image raster: 1000 marks over a 10k-row file, a slider over most of the bar (the
-- most blending)
hl.refresh()
local mlist = {}
for i = 1, 1000 do
	local y = i * 9.7
	mlist[i] = { y, y + 1, ({ "error", "warn", "add", "change", "search" })[i % 5 + 1] }
end
if image.available then
	for _, sz in ipairs({ { 10, 20, "10x1000 px: 50 rows of 10x20" }, { 21, 64, "21x3200 px: 50 rows of 21x64" } }) do
		local w, h = sz[1], 50 * sz[2]
		budget(
			("image raster (%s, 1000 marks)"):format(sz[3]),
			median(50, function()
				image.raster({
					w = w,
					h = h,
					dpr = w / 14,
					ratio = h / 10049,
					marks = mlist,
					cursor = 2500,
					slider = { math.floor(h * 0.1), math.floor(h * 0.9) },
					palette = hl.palette,
				})
			end),
			2.0
		)
	end
end
local cmarks = {}
for i, m in ipairs(mlist) do
	cmarks[i] = { m[1] * 50 / 10049, m[2] * 50 / 10049, m[3] }
end
budget(
	"cells layout (50 rows, 1000 marks)",
	median(50, function()
		cells.layout(50, { 10, 90 }, cmarks, 12.5, hl.palette)
	end),
	0.5
)

print(("scrollbar perf: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end
vim.cmd("qa!")

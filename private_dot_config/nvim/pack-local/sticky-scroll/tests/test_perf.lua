-- Time budgets: nvim --clean --headless -l pack-local/sticky-scroll/tests/test_perf.lua
-- Measured 2026-12-14 at load 9: indent build 100k lines 24 ms, a scroll 0.1-0.3 ms.
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
vim.opt.runtimepath:append(vim.fn.fnamemodify(here, ":h"))

local api = vim.api
local ss = require("sticky_scroll")
local model = require("sticky_scroll.model")
ss.setup({})

local failed = 0
local function budget(label, ms, n, fn)
	fn() -- warm
	local t0 = vim.uv.hrtime()
	for _ = 1, n do
		fn()
	end
	local avg = (vim.uv.hrtime() - t0) / 1e6 / n
	local ok = avg <= ms
	if not ok then
		failed = failed + 1
	end
	print(("%s %-44s %8.3f ms (budget %g)"):format(ok and "ok  " or "FAIL", label, avg, ms))
end

local function lines(n)
	local out = {}
	local i = 0
	while #out < n do
		i = i + 1
		out[#out + 1] = ("function f%d()"):format(i)
		out[#out + 1] = "  local t = {"
		for k = 1, 30 do
			out[#out + 1] = ("    a%d = %d,"):format(k, k)
		end
		out[#out + 1] = "  }"
		out[#out + 1] = "  if t then"
		for k = 1, 20 do
			out[#out + 1] = ("    print(%d)"):format(k)
		end
		out[#out + 1] = "  end"
		out[#out + 1] = "end"
	end
	return out
end

local win = api.nvim_get_current_win()
local top = 1
local function scroll(n)
	top = top + 137
	local t = top % (n - 100) + 1
	vim.fn.winrestview({ topline = t, lnum = t + 8 })
end

vim.cmd("enew")
local big = api.nvim_get_current_buf()
api.nvim_buf_set_lines(big, 0, -1, false, lines(100000))
budget("indentation scopes, 100k lines (per edit)", 150, 5, function()
	model.forget(big)
	model.indent(big)
end)
budget("a scroll, indentation, 100k lines", 2, 500, function()
	scroll(100000)
	ss._settle(win)
end)

vim.cmd("enew")
local lua = api.nvim_get_current_buf()
api.nvim_buf_set_lines(lua, 0, -1, false, lines(10000))
vim.bo[lua].filetype = "lua"
vim.treesitter.start(lua, "lua")
budget("a scroll, treesitter folds, 10k lines", 3, 300, function()
	scroll(10000)
	ss._settle(win)
end)
vim.wo[win].wrap = true
budget("a scroll, treesitter folds, wrapped", 3, 300, function()
	scroll(10000)
	ss._settle(win)
end)

print(("sticky-scroll perf: %s"):format(failed == 0 and "all within budget" or (failed .. " over budget")))
if failed > 0 then
	os.exit(1)
end
vim.cmd("qa!")

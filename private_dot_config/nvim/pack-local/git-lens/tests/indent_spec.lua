-- Blame text at the code's indentation, with the indent guides, pinned on sideways scroll.
-- Run: XDG_CACHE_HOME=$(mktemp -d) nvim --clean --headless -l pack-local/git-lens/tests/indent_spec.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
local check = H.check

vim.o.columns, vim.o.lines = 120, 40
vim.o.tabstop, vim.o.shiftwidth, vim.o.expandtab = 4, 4, false
vim.o.wrap = false
vim.o.sidescroll = 1

local repo = H.new_repo()
local file = repo .. "/nested.lua"
vim.fn.writefile({
	"local M = {}", -- 1
	"", -- 2
	"function M.run(items)", -- 3
	"\tfor _, item in ipairs(items) do", -- 4
	"\t\tif item.ok then", -- 5
	"\t\t\tprint(item.name)", -- 6
	"", -- 7
	"\t\t\tprint(item.value)", -- 8
	"\t\tend", -- 9
	"\tend", -- 10
	"end", -- 11
	"", -- 12
	"M.obj = {", -- 13
	"\tmethod = function(self)", -- 14
	"\t\treturn self", -- 15
	"\tend,", -- 16
	"}", -- 17
	"", -- 18
	"return M", -- 19
}, file)
H.commit(repo, "nested code", "Alice", os.time() - 3 * 86400)

local lens = require("git_lens")
lens.setup({ debounce_ms = 20 })
vim.cmd("edit " .. vim.fn.fnameescape(file))
local buf = api.nvim_get_current_buf()
local win = api.nvim_get_current_win()
check("blame loaded", vim.wait(5000, function()
	return lens._debug(buf).state and lens._debug(buf).state.blame ~= nil
end))

local function cur()
	local d = lens._debug(buf).current[1]
	return d and { row = d.row, lead = d.leads[#d.leads], text = d.lines[#d.lines], chunks = d.chunks[#d.chunks] }
end
local function block(row)
	for _, b in ipairs(lens._debug(buf).blocks) do
		if b.row == row then
			return { lead = b.leads[1], text = b.lines[1], chunks = b.chunks[1] }
		end
	end
end
local function move(lnum, col)
	api.nvim_win_set_cursor(win, { lnum, col or 0 })
	lens._internal.render_current(buf, win)
	return cur()
end

-- without indent guides: blanks as wide as the indentation (tabs count 4 cells)
local c = move(6)
check("cursor line at depth 3: 12 blank cells before the text", c and c.lead == string.rep(" ", 12) and c.text:find("Alice", 1, true) == 1, c)
c = move(4)
check("depth 1: 4 cells", c and c.lead == "    ", c)
c = move(1)
check("top level: none", c and c.lead == "", c)
lens._internal.render_blocks(buf, win)
local b = block(13) -- "\tmethod = function(self)" (0-based row 13)
check("block header over a method: at its indentation", b and b.lead == "    ", { b, lens._debug(buf).blocks })
b = block(2) -- "function M.run(items)"
check("block header at top level: none", b and b.lead == "", b)

-- sideways scroll: the blanks shrink by the scrolled amount, then the text is pinned
c = move(6)
vim.fn.winrestview({ leftcol = 5 })
vim.api.nvim_exec_autocmds("WinScrolled", { pattern = tostring(win), modeline = false, data = {} })
lens._internal.relead(buf)
c = cur()
check("scrolled 5: 7 cells left before the text", c and c.lead == string.rep(" ", 7), c)
vim.fn.winrestview({ leftcol = 30 })
lens._internal.relead(buf)
c = cur()
check("scrolled past the indentation: the text at the left edge", c and c.lead == "", c)
vim.fn.winrestview({ leftcol = 0 })
lens._internal.relead(buf)
check("back: 12 cells", cur().lead == string.rep(" ", 12), cur())

-- a narrow window keeps 20 cells of the text in view
vim.cmd("vsplit")
local narrow = api.nvim_get_current_win()
api.nvim_win_set_width(narrow, 28)
api.nvim_win_set_cursor(narrow, { 6, 0 })
lens._internal.render_current(buf, narrow)
local info = vim.fn.getwininfo(narrow)[1]
c = cur()
check("narrow window: blanks capped so 20 cells of text show", c and #c.lead == math.max(0, 28 - info.textoff - 20), { c, info.textoff })
vim.cmd("close")
api.nvim_set_current_win(win)

-- with indent-blankline: its guides for the row, highlights included, followed when it redraws
local ibl_path = vim.fn.expand("~/.local/share/nvim/site/pack/core/opt/indent-blankline.nvim")
if vim.uv.fs_stat(ibl_path) then
	vim.opt.runtimepath:append(ibl_path)
	vim.o.list = true
	vim.o.listchars = "tab:  ,precedes:«,extends:»"
	require("ibl").setup({ indent = { tab_char = "▎" }, scope = { enabled = false } })
	lens.setup({ debounce_ms = 20 }) -- hooks indent-blankline now that it is loaded
	require("ibl").refresh(buf)
	vim.wait(200, function()
		return false
	end)
	c = move(6)
	check("guides copied: ▎ every 4 cells", c and c.lead == "▎   ▎   ▎   ", c)
	local hl = c and c.chunks[1][2]
	check("guide highlight kept", type(hl) == "table" and vim.tbl_contains(hl, "@ibl.indent.char.1"), hl)
	c = move(7) -- blank line inside the block: ibl's guides decide the depth
	check("blank line: as deep as its guides", c and c.lead:sub(1, 3) == "▎" and vim.fn.strdisplaywidth(c.lead) >= 8, c)
	-- indent-blankline redraws with other guides: the marks follow once it is done
	c = move(6)
	require("ibl").update({ indent = { char = "|", tab_char = "|" } })
	require("ibl").refresh(buf)
	check("redrawn guides followed", vim.wait(1000, function()
		local now = cur()
		return now and now.lead == "|   |   |   "
	end), cur())
	-- sideways: ibl cuts its guides to the view; the copy follows
	require("ibl").update({ indent = { char = "▎", tab_char = "▎" } })
	vim.fn.winrestview({ leftcol = 4 })
	require("ibl").refresh(buf)
	check("scrolled one level: one guide less", vim.wait(1000, function()
		local now = cur()
		return now and now.lead == "▎   ▎   "
	end), cur())
else
	print("skip indent-blankline cases: not installed at " .. ibl_path)
end

H.finish({ repo })

-- Run with nvim --clean --headless -l this-file.lua.
-- Markdown opens soft-wrapped (vim-pencil soft mode, ftplugin/markdown.lua) in every
-- window it is shown in, however it was loaded; code windows are never touched.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local api = vim.api

local pencil = vim.fs.joinpath(vim.fn.stdpath("data"), "site", "pack", "core", "opt", "vim-pencil")
if not vim.uv.fs_stat(pencil) then
	print("markdown_wrap: skipped (vim-pencil not installed)")
	return
end
vim.opt.rtp:prepend(pencil)
vim.opt.rtp:prepend(root) -- ftplugin/markdown.lua
vim.cmd("runtime! plugin/pencil.vim")
vim.cmd("filetype plugin on")
vim.o.wrap = false
vim.o.list = true

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local function file(name, lines)
	local path = vim.fs.joinpath(dir, name)
	vim.fn.writefile(lines, path)
	return path
end
local long = ("word "):rep(60)
local md = {}
for _, n in ipairs({ "a", "b", "c", "d", "e" }) do
	md[n] = file(n .. ".md", { "# " .. n, "", long })
end
local code = file("code.lua", { "local x = 1", "return x" })

local passed, failed = 0, 0
local function check(name, ok)
	if ok then
		passed = passed + 1
	else
		failed = failed + 1
		print("FAIL " .. name)
	end
end
local function soft(win)
	local wo = vim.wo[win or 0]
	return wo.wrap and wo.linebreak and wo.breakindent and not wo.list
end
local function plain(win)
	local wo = vim.wo[win or 0]
	return not wo.wrap and not wo.linebreak and wo.list
end

vim.cmd.edit(code)
check("code window: nowrap", plain())
vim.cmd.edit(md.a)
check(":edit a.md: soft wrap", soft())
vim.cmd.edit(code)
check("back to code: nowrap", plain())
vim.cmd.buffer(vim.fn.bufnr(md.a))
check(":buffer a.md: soft wrap", soft())

-- loaded without a window first (LSP jump, preview, :badd), shown later
vim.cmd.edit(code)
local b = vim.fn.bufadd(md.b)
vim.fn.bufload(b)
api.nvim_win_set_buf(0, b)
check("bufload, then nvim_win_set_buf: soft wrap", soft())
vim.cmd.edit(code)
check("code after it: nowrap", plain())

local codewin = api.nvim_get_current_win()
local d = vim.fn.bufadd(md.d)
vim.fn.bufload(d)
local float = api.nvim_open_win(d, false, { relative = "editor", row = 1, col = 1, width = 30, height = 4 })
check("preview float (not entered): soft wrap", soft(float))
check("the current code window untouched", plain(codewin))
api.nvim_win_close(float, true)
vim.cmd.edit(md.d)
check(":edit after a preview loaded it: soft wrap", soft())

-- a scratch buffer getting ft=markdown never touches the current window
vim.cmd.edit(code)
local scratch = api.nvim_create_buf(false, true)
vim.bo[scratch].filetype = "markdown"
check("scratch ft=markdown: code window untouched", plain())

vim.cmd("vsplit " .. vim.fn.fnameescape(md.c))
check(":vsplit c.md: soft wrap", soft())
vim.cmd("only")

-- toggled off by hand: stays off when shown again
vim.cmd.edit(md.e)
vim.cmd("TogglePencil")
check("TogglePencil: off", not vim.wo.wrap)
vim.cmd.edit(code)
vim.cmd.buffer(vim.fn.bufnr(md.e))
check("shown again after TogglePencil off: still off", not vim.wo.wrap)
vim.cmd("TogglePencil")
check("TogglePencil again: soft wrap", soft())

vim.fn.delete(dir, "rf")
print(("markdown_wrap: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end

local opt = vim.o
local api = vim.api
opt.termguicolors = true

-- Read/write the host text clipboard through a scoped socket, not OSC 52 queries.
if vim.fn.filereadable("/run/.containerenv") == 1 then
	local helper = vim.fn.expand("~/.config/opencode/helpers/clipboard.py")
	local copy = { "python3", helper, "copy" }
	local paste = { "python3", helper, "paste" }
	vim.g.clipboard = {
		name = "Host clipboard bridge",
		copy = { ["+"] = copy, ["*"] = copy },
		paste = { ["+"] = paste, ["*"] = paste },
		cache_enabled = 0,
	}
end

vim.g.mapleader = " "

-- Built-in message/cmdline UI (ui2) and LSP progress; set up before plugins so
-- startup messages already go through it.
require("config.ui")

-- Plugins: built-in vim.pack. Every file in lua/plugins/ is sourced alphabetically.
local pack = require("config.pack")
pack.add_local("core") -- shared helpers for pack-local plugins
pack.load_all()

require("config.diagnostic")
require("config.fold")
require("config.ibus").setup() -- IBus on English outside insert mode

opt.clipboard = "unnamedplus"
opt.number = true
opt.relativenumber = false
opt.cursorline = true
opt.autoindent = true
opt.expandtab = false
opt.tabstop = 4
opt.shiftwidth = 4
opt.wrap = false
-- 'list' only for the markers of a view scrolled sideways: « on lines with text hidden
-- on the left (the first indent guide is scrolled off then), » on lines going on past
-- the right edge. Tabs stay blank.
opt.list = true
opt.listchars = "tab:  ,precedes:«,extends:»"
opt.showtabline = 0
opt.scrolloff = 0
opt.smoothscroll = true
opt.display = "lastline"
opt.guicursor = "a:block,n-i-r-cr-i-ci:blinkwait500-blinkon500-blinkoff500,r-cr:hor30,i-ci-ve:ver50"
opt.cmdheight = 0

api.nvim_set_hl(0, "NormalFloat", { bg = "#403b42" })
api.nvim_set_hl(0, "FloatBorder", { bg = "#403b42", fg = "#6b6d80" })
api.nvim_set_hl(0, "FloatTitle", { bg = "#403b42", fg = "#a7f3d0" })
api.nvim_set_hl(0, "HelpNormal", { bg = "#29262a" })
api.nvim_set_hl(0, "HelpBorder", { fg = "#8a8399", bg = "#29262a" })
api.nvim_set_hl(0, "LineNr", { fg = "#9390a6" })
api.nvim_set_hl(0, "CursorLineNr", { fg = "white" })

vim.filetype.add({
	extension = {
		ejs = "html",
	},
})

if not vim.g.neovide then
	-- Set transparency for the main text
	vim.api.nvim_set_hl(0, "Normal", { bg = "NONE", ctermbg = "NONE" })
	vim.api.nvim_set_hl(0, "NormalNC", { bg = "NONE", ctermbg = "NONE" })
	-- Optional: Remove backgrounds from side columns to avoid "blocks"
	vim.api.nvim_set_hl(0, "LineNr", { bg = "none", ctermbg = "NONE" })
	vim.api.nvim_set_hl(0, "SignColumn", { bg = "none", ctermbg = "NONE" })
	vim.api.nvim_set_hl(0, "EndOfBuffer", { bg = "none", ctermbg = "NONE" }) -- The ~ symbols at the end
end

------------------------------------------------------
----------------- KEY MAPS ----------------------------
-------------------------------------------------------

--------- Miscalaneous ------------------------------
vim.keymap.set("i", "jj", "<ESC>", { noremap = true, desc = "<Escape>" })
vim.keymap.set({ "i", "c" }, "<C-BS>", "<C-w>", { noremap = true, desc = "Delete word backward in insert mode" })
vim.keymap.set({ "i", "c" }, "<C-Left>", "<S-Left>", { noremap = true, desc = "Delete word backward in insert mode" })
vim.keymap.set({ "i", "c" }, "<C-Right>", "<S-Right>", { noremap = true, desc = "Delete word backward in insert mode" })
vim.keymap.set("n", "<BS>", ":noh<Enter>", { noremap = true, desc = "Remove Highlighting" })
vim.keymap.set("c", "<Esc>", "<c-c>", { noremap = true, desc = "Cancel command line" })
vim.keymap.set("n", "<leader>ww", "<Cmd>w<CR>", { noremap = true, desc = "Save" })
vim.keymap.set("n", "<leader>wq", "<Cmd>wq<CR>", { noremap = true, desc = "Save & Close" })
vim.keymap.set("n", "<leader>wa", "<Cmd>wqa<CR>", { noremap = true, desc = "Save & Close All" })
vim.keymap.set("n", "<leader>qq", "<Cmd>q<CR>", { noremap = true, desc = "Close" })
vim.keymap.set("n", "<leader>q1", "<Cmd>q!<CR>", { noremap = true, desc = "Force Close" })
vim.keymap.set("n", "<leader>qa", "<Cmd>qa<CR>", { noremap = true, desc = "Close all" })
vim.keymap.set("n", "<leader>;;", ":", { noremap = true, desc = "Vim command" })
vim.keymap.set("n", "<leader>;l", ":lua ", { noremap = true, desc = "Lua command" })
vim.keymap.set("n", "<leader>;h", ":help ", { noremap = true, desc = "Help command" })
vim.keymap.set("n", "<leader>sm", "<cmd>messages<cr>", { noremap = true, desc = "Show messages" })

vim.keymap.set("n", "<leader>gl", function()
	vim.cmd([[ edit vim.fn.expand('%:p:h') ]])
end, { noremap = true, desc = "Goto  Link/File" })

local bufs_with_exit_shortcuts = {}
api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
	pattern = "*",
	callback = function(args)
		local buf = args.buf
		if
			(not vim.bo[buf].modifiable or vim.bo[buf].filetype == "checkhealth")
			and bufs_with_exit_shortcuts[buf] == nil
		then
			bufs_with_exit_shortcuts[buf] = true
			vim.keymap.set({ "n", "v" }, "q", function()
				api.nvim_buf_delete(buf, { force = true })
			end, { buffer = buf, noremap = true, desc = "Exit" })
			vim.keymap.set({ "n", "v", "c", "i" }, "<C-c>", function()
				api.nvim_buf_delete(buf, { force = true })
			end, { buffer = buf, noremap = true, desc = "Exit" })
		end
	end,
})
api.nvim_create_autocmd({ "BufDelete", "BufUnload", "BufHidden" }, {
	pattern = "*",
	callback = function(args)
		if bufs_with_exit_shortcuts[args.buf] then
			bufs_with_exit_shortcuts[args.buf] = nil
		end
	end,
})

api.nvim_create_autocmd("FileType", {
	pattern = "help",
	callback = function()
		vim.wo.winhighlight = "Normal:HelpNormal,NormalNC:HelpNormal,EndOfBuffer:HelpNormal,WinSeparator:HelpBorder"
	end,
})
--------------------------------------------------

--------- Switch Buffer ------------------------------
vim.keymap.set("n", "<leader>bh", function()
	vim.cmd([[ bprevious ]])
end, { noremap = true, desc = "Previous Buffer" })

vim.keymap.set("n", "<leader>bl", function()
	vim.cmd([[ bnext ]])
end, { noremap = true, desc = "Next Buffer" })
--------------------------------------------------

--------- Jumps ------------------------------
vim.keymap.set({ "n", "i" }, "<c-h>", "<c-o>", { noremap = true, desc = "Previous Jump" })
vim.keymap.set({ "n", "i" }, "<c-l>", "<c-i>", { noremap = true, desc = "Next Jump" })
--------------------------------------------------

require("init_python_loader")
require("neovide")

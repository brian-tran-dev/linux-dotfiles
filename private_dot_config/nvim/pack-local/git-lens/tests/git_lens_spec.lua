-- Run: XDG_CACHE_HOME=$(mktemp -d) nvim --clean --headless -l pack-local/git-lens/tests/git_lens_spec.lua
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local plugin_root = vim.fn.fnamemodify(here, ":h")
local pack_local = vim.fn.fnamemodify(plugin_root, ":h")
vim.opt.runtimepath:append(pack_local .. "/core")
vim.opt.runtimepath:append(plugin_root)
vim.cmd("filetype on")

local failures = 0
local function check(name, cond, detail)
	if cond then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. (detail and ("\n     " .. vim.inspect(detail)) or ""))
	end
end

-- Build a throwaway repo with commits by two authors.
local repo = vim.fn.tempname()
vim.fn.mkdir(repo, "p")
local now = os.time()
local function git(args, env)
	local cmd = { "git", "-C", repo }
	vim.list_extend(cmd, args)
	local res = vim.system(cmd, { env = env, text = true }):wait()
	assert(res.code == 0, table.concat(cmd, " ") .. "\n" .. (res.stderr or ""))
end
local function author_env(name, t)
	local date = tostring(t) .. " +0000"
	return {
		GIT_AUTHOR_NAME = name,
		GIT_AUTHOR_EMAIL = name:lower() .. "@example.com",
		GIT_COMMITTER_NAME = name,
		GIT_COMMITTER_EMAIL = name:lower() .. "@example.com",
		GIT_AUTHOR_DATE = date,
		GIT_COMMITTER_DATE = date,
	}
end
git({ "init", "-q" })
local file = repo .. "/sample.lua"
vim.fn.writefile({
	"local function a()",
	"  return 1",
	"end",
	"",
	"local function b()",
	"  local x = 1",
	"  return x",
	"end",
}, file)
git({ "add", "sample.lua" })
git({ "commit", "-q", "-m", "initial version\n\nbody text" }, author_env("Alice", now - 10 * 86400))
vim.fn.writefile({
	"local function a()",
	"  return 1",
	"end",
	"",
	"local function b()",
	"  local x = 2",
	"  return x",
	"end",
}, file)
git({ "commit", "-q", "-am", "tweak b \27[31mred\27[0m" }, author_env("Bob", now - 2 * 3600))

-- Unit: relative time
local fmt = require("git_lens.format")
check("relative minutes", fmt.relative(now - 300, now) == "5 minutes ago")
check("relative yesterday", fmt.relative(now - 30 * 3600, now) == "yesterday")
check("relative weeks", fmt.relative(now - 10 * 86400, now) == "1 week ago")
check("relative years", fmt.relative(now - 800 * 86400, now) == "2 years ago")

local lens = require("git_lens")
lens.setup({ debounce_ms = 20 })
vim.cmd("edit " .. vim.fn.fnameescape(file))
local buf = vim.api.nvim_get_current_buf()

local function wait_blame()
	return vim.wait(5000, function()
		local d = lens._debug(buf)
		return d.state and d.state.blame ~= nil and #d.blocks + #d.current > 0
	end, 20)
end

vim.api.nvim_win_set_cursor(0, { 1, 0 })
check("blame finished", wait_blame())
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
local d = lens._debug(buf)

local function block_at(row)
	for _, b in ipairs(d.blocks) do
		if b.row == row then
			return b.lines
		end
	end
end

-- Cursor on row 0 (function a): same commit as block -> only current-line mark, no block header there.
check("no duplicate header on cursor row", block_at(0) == nil, d.blocks)
check("current line text", d.current[1] and d.current[1].row == 0 and #d.current[1].lines == 1
	and d.current[1].lines[1] == "Alice, 1 week ago • initial version", d.current)
check("block b header is most recent commit", block_at(4) and block_at(4)[1] == "Bob, 2 hours ago • tweak b red", d.blocks)
check("escape sequences stripped", not (block_at(4) or { "" })[1]:find("\27", 1, true))

-- Cursor on row 4 (function b line is Alice's, block is Bob's) -> two lines, block first.
vim.api.nvim_win_set_cursor(0, { 5, 0 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
d = lens._debug(buf)
check("header for a restored when cursor leaves", block_at(0) and block_at(0)[1] == "Alice, 1 week ago • initial version", d.blocks)
check("block mark hidden on cursor row", block_at(4) == nil, d.blocks)
check("combined mark: block then current", d.current[1] and d.current[1].row == 4
	and vim.deep_equal(d.current[1].lines, { "Bob, 2 hours ago • tweak b red", "Alice, 1 week ago • initial version" }), d.current)

-- Placement: default column (not leftcol), no horizontal scroll.
local mark = vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_get_namespaces().git_lens_current, 0, -1, { details = true })[1]
check("virt_lines above, not leftcol, trunc overflow", mark and mark[4].virt_lines_above == true
	and not mark[4].virt_lines_leftcol and mark[4].virt_lines_overflow == "trunc", mark and mark[4])

-- Unsaved edit -> uncommitted.
vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "  return 42" })
vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
local changed = vim.wait(5000, function()
	d = lens._debug(buf)
	return block_at(0) and block_at(0)[1] == "You • Uncommitted changes"
end, 20)
check("unsaved edit shows uncommitted", changed, d.blocks)

-- Toggle off clears everything.
lens.toggle()
d = lens._debug(buf)
check("toggle off clears marks", #d.blocks == 0 and #d.current == 0)
lens.toggle()
check("toggle on re-renders", wait_blame())

-- Disk cache round trip.
local blame = require("git_lens.blame")
local enc = blame.encode({ lines = { "a", "a", "b" }, commits = { a = { author = "A" } } })
local dec = blame.decode(enc)
check("cache encode/decode", dec and vim.deep_equal(dec.lines, { "a", "a", "b" }) and dec.commits.a.author == "A")

-- Non-git file -> nothing rendered, no error.
local other = vim.fn.tempname() .. ".lua"
vim.fn.writefile({ "local function z()", "end" }, other)
vim.cmd("edit " .. vim.fn.fnameescape(other))
local obuf = vim.api.nvim_get_current_buf()
vim.wait(500)
local od = lens._debug(obuf)
check("non-git file renders nothing", #od.blocks == 0 and #od.current == 0)

vim.fn.delete(repo, "rf")
print(failures == 0 and "ALL PASSED" or (failures .. " FAILED"))
vim.cmd(failures == 0 and "qa!" or "cq!")

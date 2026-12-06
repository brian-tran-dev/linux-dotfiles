-- Run: nvim --clean --headless -l pack-local/pack-ui/tests/pack_ui_spec.lua
vim.env.XDG_CACHE_HOME = vim.fn.tempname() -- keep the real cache untouched
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local plugin_root = vim.fn.fnamemodify(here, ":h")
local pack_local = vim.fn.fnamemodify(plugin_root, ":h")
vim.opt.runtimepath:append(pack_local .. "/core")
vim.opt.runtimepath:append(plugin_root)
vim.o.columns, vim.o.lines = 140, 40

local failures = 0
local function check(name, cond, detail)
	if cond then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. (detail and ("\n     " .. vim.inspect(detail)) or ""))
	end
end

local function sh(args, cwd)
	local res = vim.system(args, { cwd = cwd, text = true, env = {
		GIT_AUTHOR_NAME = "T", GIT_AUTHOR_EMAIL = "t@example.com",
		GIT_COMMITTER_NAME = "T", GIT_COMMITTER_EMAIL = "t@example.com",
	} }):wait()
	assert(res.code == 0, table.concat(args, " ") .. "\n" .. (res.stderr or ""))
	return vim.trim(res.stdout)
end

-- Fake config dir: lua/plugins loaders + pack-local plugins.
local cfg = vim.fn.tempname()
vim.fn.mkdir(cfg .. "/lua/plugins", "p")
vim.fn.mkdir(cfg .. "/pack-local/rules", "p")
vim.fn.mkdir(cfg .. "/pack-local/core", "p")
vim.fn.mkdir(cfg .. "/pack-local/git-lens", "p")
vim.fn.writefile({ "local pack = require('config.pack')", 'pack.add({ "owner/alpha" })', "require('alpha').setup()" },
	cfg .. "/lua/plugins/alpha.lua")
vim.fn.writefile({ 'require("config.pack").add_local("git-lens")' }, cfg .. "/lua/plugins/git-lens.lua")

-- Real git repos so "check" can fetch from a local origin (no network).
local base = vim.fn.tempname()
vim.fn.mkdir(base, "p")
local origin = base .. "/origin"
vim.fn.mkdir(origin, "p")
sh({ "git", "init", "-q", "-b", "main" }, origin)
local function commit(msg, tag)
	vim.fn.writefile({ msg }, origin .. "/f.txt")
	sh({ "git", "add", "f.txt" }, origin)
	sh({ "git", "commit", "-q", "-m", msg }, origin)
	if tag then
		sh({ "git", "tag", tag }, origin)
	end
	return sh({ "git", "rev-parse", "HEAD" }, origin)
end
local c1 = commit("one", "v1.0.0")
local c2 = commit("two", "v1.1.0")
commit("three", "v2.0.0")
local c4 = commit("four")
local alpha = base .. "/alpha"
local beta = base .. "/beta"
sh({ "git", "clone", "-q", origin, alpha })
sh({ "git", "clone", "-q", origin, beta })
sh({ "git", "checkout", "-q", c1 }, alpha) -- tracks default branch, 3 behind
sh({ "git", "checkout", "-q", "v1.0.0" }, beta) -- range 1.*, one tag behind (v1.1.0)

local fake = {
	{ active = true, path = alpha, rev = c1, spec = { name = "alpha", src = "https://github.com/owner/alpha" } },
	{ active = false, path = beta, rev = c1, spec = { name = "beta", src = "https://github.com/owner/beta.git", version = vim.version.range("1.*") } },
}
vim.pack.get = function()
	return vim.deepcopy(fake)
end
local deleted
vim.pack.del = function(names)
	deleted = names
end
local updated
vim.pack.update = function(names, opts)
	updated = { names = names, opts = opts }
end

local ui = require("pack_ui")
ui.setup({ config_dir = cfg })
ui.open()
local st = ui._state()
local lines = vim.api.nvim_buf_get_lines(st.buf, 0, -1, false)
local text = table.concat(lines, "\n")

check("header stats", lines[1]:find("2 managed · 1 active · 2 local", 1, true), lines[1])
check("help line lists keys", lines[2]:find("u update", 1, true) and lines[2]:find("c check", 1, true)
	and lines[2]:find("<CR> loader", 1, true), lines[2])
check("alpha row active with default branch", text:find("● alpha%s+default branch%s+" .. c1:sub(1, 7)), lines)
check("beta row inactive with range", text:find("○ beta%s+1.0.0 %- 2.0.0%s+" .. c1:sub(1, 7) .. "%s+inactive"), lines)
check("local plugins listed, rules excluded", text:find("◆ core") and text:find("◆ git%-lens") and not text:find("rules"), lines)
check("float has rounded border", vim.api.nvim_win_get_config(st.win).border ~= nil)

local maps = {}
for _, m in ipairs(vim.api.nvim_buf_get_keymap(st.buf, "n")) do
	maps[m.lhs] = true
end
for _, k in ipairs({ "u", "U", "c", "L", "d", "X", "o", "l", "<CR>", "R", "q", "<Esc>", "<C-C>" }) do
	check("keymap " .. k, maps[k], vim.tbl_keys(maps))
end

-- Loader lookup.
local function item(name)
	for _, it in pairs(st.items) do
		if it.name == name then
			return it
		end
	end
end
local f, l = ui.find_loader(item("alpha"))
check("loader for pack plugin", f and f:find("alpha.lua$") and l == 2, { f, l })
f, l = ui.find_loader(item("git-lens"))
check("loader for local plugin", f and f:find("git%-lens.lua$") and l == 1, { f, l })

local function cursor_to(name)
	for lnum, it in pairs(st.items) do
		if it.name == name then
			vim.api.nvim_win_set_cursor(st.win, { lnum, 0 })
		end
	end
end

-- Delete refuses active plugins, works for inactive ones (with confirm stubbed).
vim.fn.confirm = function()
	return 1
end
cursor_to("alpha")
ui.actions.delete()
check("delete refuses active plugin", deleted == nil)
cursor_to("beta")
ui.actions.delete()
check("delete inactive plugin", deleted and deleted[1] == "beta", deleted)
deleted = nil
ui.actions.clean()
check("clean deletes all inactive", deleted and vim.deep_equal(deleted, { "beta" }), deleted)

-- Check for updates against the local origin.
ui.actions.check()
local done = vim.wait(10000, function()
	return not st.checking
end, 50)
check("check finished", done)
lines = vim.api.nvim_buf_get_lines(st.buf, 0, -1, false)
text = table.concat(lines, "\n")
check("alpha 3 commits behind", text:find("alpha.-↑ 3 new commits"), lines)
check("beta 1 commit behind (v1.1.0 within 1.*)", text:find("beta.-↑ 1 new commit"), lines)
check("last check shown", lines[1]:find("last check: just now", 1, true), lines[1])
local cached = require("pack_ui.check").load()
check("check result cached", cached and cached.plugins.alpha.behind == 3, cached)
check("result records the revision it was computed for", cached and cached.plugins.alpha.rev == c1, cached)

-- After an update or restore the stored count belongs to another revision: don't show it.
local function row(name)
	for _, l in ipairs(vim.api.nvim_buf_get_lines(st.buf, 0, -1, false)) do
		if l:find(" ● " .. name .. " ", 1, true) or l:find(" ○ " .. name .. " ", 1, true) then
			return l
		end
	end
	return ""
end
fake[1].rev = c4 -- updated to the target the check found
ui.actions.refresh()
local r = row("alpha")
check("updated to the target: up to date", r:find("up to date", 1, true) and not r:find("new commit"), r)
fake[1].rev = c2 -- moved elsewhere (e.g. lockfile restore)
ui.actions.refresh()
r = row("alpha")
check("other revision: needs re-check", r:find("needs re-check", 1, true) and not r:find("new commit"), r)
fake[1].rev = c1
ui.actions.refresh()
check("same revision: count shown again", row("alpha"):find("↑ 3 new commits", 1, true), row("alpha"))
-- A cache written before results stored their revision.
require("pack_ui.check").save({ time = os.time(), plugins = { alpha = { behind = 3, target = c4 } } })
ui.actions.refresh()
check("old cache without revision: needs re-check", row("alpha"):find("needs re-check", 1, true), row("alpha"))

-- Update one closes panel and calls vim.pack.update.
cursor_to("alpha")
ui.actions.update()
check("update one", updated and updated.names and updated.names[1] == "alpha", updated)
check("panel closed after update", st.win == nil)

ui.open()
ui.actions.restore()
check("restore lockfile", updated and updated.names == nil and updated.opts.target == "lockfile", updated)

vim.fn.delete(base, "rf")
vim.fn.delete(cfg, "rf")
print(failures == 0 and "ALL PASSED" or (failures .. " FAILED"))
vim.cmd(failures == 0 and "qa!" or "cq!")

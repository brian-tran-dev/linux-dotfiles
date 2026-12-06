-- Run: nvim --clean --headless -l pack-local/pack-ui/tests/check_spec.lua
-- Robustness of the update check, with local repos only: fake `ssh` programs stand in for
-- remotes that hang or refuse, so nothing touches the network.
vim.env.XDG_CACHE_HOME = vim.fn.tempname() -- keep the real cache untouched
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local plugin_root = vim.fn.fnamemodify(here, ":h")
local pack_local = vim.fn.fnamemodify(plugin_root, ":h")
vim.opt.runtimepath:append(pack_local .. "/core")
vim.opt.runtimepath:append(plugin_root)
vim.o.columns, vim.o.lines = 160, 40

local failures = 0
local function check(name, cond, detail)
	if cond then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. (detail ~= nil and ("\n     " .. vim.inspect(detail)) or ""))
	end
end

local base = vim.fn.tempname()
local bin = base .. "/bin"
vim.fn.mkdir(bin, "p")

-- Hermetic git: no global/system config, no ssh settings from the environment.
vim.fn.writefile({}, base .. "/gitconfig")
vim.env.GIT_CONFIG_GLOBAL = base .. "/gitconfig"
vim.env.GIT_CONFIG_NOSYSTEM = "1"
vim.env.GIT_SSH_COMMAND = nil
vim.env.GIT_SSH = nil
vim.env.PACKUI_TEST_DIR = base
vim.env.PATH = bin .. ":" .. vim.env.PATH

local function script(name, lines)
	local path = bin .. "/" .. name
	vim.fn.writefile(vim.list_extend({ "#!/bin/sh" }, lines), path)
	vim.fn.setfperm(path, "rwx------")
	return path
end
-- `ssh` on PATH (used through our GIT_SSH_COMMAND): logs, then hangs like a password prompt.
script("ssh", {
	'echo "$$ $*" >> "$PACKUI_TEST_DIR/ssh.log"',
	'echo "prompt=$GIT_TERMINAL_PROMPT" >> "$PACKUI_TEST_DIR/env.log"',
	"exec sleep 300",
})
-- The user's own ssh commands (core.sshCommand / GIT_SSH_COMMAND): log and refuse.
local own_ssh =
	script("own-ssh", { 'echo "$*" >> "$PACKUI_TEST_DIR/own-ssh.log"', 'echo "own ssh refused" >&2', "exit 1" })
local user_ssh =
	script("user-ssh", { 'echo "$*" >> "$PACKUI_TEST_DIR/user-ssh.log"', 'echo "user ssh refused" >&2', "exit 1" })

local function readlines(path)
	return vim.uv.fs_stat(path) and vim.fn.readfile(path) or {}
end

local function sh(args, cwd)
	local res = vim.system(
		args,
		{
			cwd = cwd,
			text = true,
			env = {
				GIT_AUTHOR_NAME = "T",
				GIT_AUTHOR_EMAIL = "t@example.com",
				GIT_COMMITTER_NAME = "T",
				GIT_COMMITTER_EMAIL = "t@example.com",
			},
		}
	):wait()
	assert(res.code == 0, table.concat(args, " ") .. "\n" .. (res.stderr or ""))
	return vim.trim(res.stdout)
end

local origin = base .. "/origin"
vim.fn.mkdir(origin, "p")
sh({ "git", "init", "-q", "-b", "main" }, origin)
local function commit(msg)
	vim.fn.writefile({ msg }, origin .. "/f.txt")
	sh({ "git", "add", "f.txt" }, origin)
	sh({ "git", "commit", "-q", "-m", msg }, origin)
	return sh({ "git", "rev-parse", "HEAD" }, origin)
end
local c1 = commit("one")
sh({ "git", "tag", "v1.0.0" }, origin) -- so a range check reaches range:has()
commit("two")
commit("three")

--- A plugin folder cloned from the local origin, checked out at c1.
local function clone(name, url)
	local path = base .. "/" .. name
	sh({ "git", "clone", "-q", origin, path })
	sh({ "git", "checkout", "-q", c1 }, path)
	if url then
		sh({ "git", "remote", "set-url", "origin", url }, path)
	end
	return path
end
local function plug(name, path, extra)
	return vim.tbl_extend("force", { active = true, path = path, rev = c1, spec = { name = name } }, extra or {})
end

local check_mod = require("pack_ui.check")
check_mod.limits.fetch = 1500
check_mod.limits.git = 5000
check_mod.limits.kill_grace = 500

--- Run a check and wait for it; returns result, elapsed ms, progress calls.
local function run(plugs, wait_ms)
	local result, progress = nil, {}
	local t0 = vim.uv.hrtime()
	check_mod.run(plugs, function(r)
		result = r
	end, function(n, total)
		progress[#progress + 1] = { n, total }
	end)
	vim.wait(wait_ms or 10000, function()
		return result ~= nil
	end, 20)
	return result, (vim.uv.hrtime() - t0) / 1e6, progress
end

-- 1. Hanging remote, the user's own ssh, Lua errors and broken entries: the run still finishes.
local ok_path = clone("ok")
local plugs = {
	plug("ok", ok_path),
	plug("norev", clone("norev"), { rev = false }), -- vim.pack had no revision (rev used to be concatenated)
	plug("hang", clone("hang", "ssh://example.invalid/hang.git")),
	plug("own", clone("own", "ssh://example.invalid/own.git")),
	plug("boom", clone("boom"), { spec = { name = "boom", version = {} } }), -- not a VersionRange: errors in a callback
	{ active = true, rev = c1, spec = { name = "nopath" } },
	{ active = true, path = ok_path, rev = c1 }, -- no spec: errors before any git call
}
plugs[2].rev = nil
sh({ "git", "config", "core.sshCommand", own_ssh }, base .. "/own")

local result, elapsed, progress = run(plugs)
check("check finished despite a hanging remote", result ~= nil)
result = result or { plugins = {} }
local p = result.plugins
check(("finished after the fetch timeout (%.0f ms)"):format(elapsed), elapsed >= 1400 and elapsed < 4500, elapsed)
check("healthy plugin counted", p.ok and p.ok.behind == 2 and p.ok.rev == c1 and not p.ok.error, p.ok)
check("plugin without revision counted from HEAD", p.norev and p.norev.behind == 2 and not p.norev.error, p.norev)
check("hanging fetch fails with a timeout", p.hang and p.hang.error == "timed out after 2 s", p.hang)
check(
	"user's core.sshCommand fails normally",
	p.own and p.own.error ~= nil and not p.own.error:find("timed out"),
	p.own
)
check(
	"Lua error in a callback becomes an error entry",
	p.boom and (p.boom.error or ""):find("^internal error") ~= nil,
	p.boom
)
check("entry without path fails", p.nopath and p.nopath.error == "plugin has no path", p.nopath)
check("entry without spec fails", p["#7"] and (p["#7"].error or ""):find("^internal error") ~= nil, p["#7"])
check(
	"progress reported per plugin",
	#progress == #plugs and vim.deep_equal(progress[#progress], { #plugs, #plugs }),
	progress
)

local ssh_log = readlines(base .. "/ssh.log")
check(
	"BatchMode ssh used when nothing is configured",
	#ssh_log == 1 and ssh_log[1]:find("-oBatchMode=yes", 1, true) and ssh_log[1]:find("hang.git", 1, true),
	ssh_log
)
check(
	"git prompts disabled",
	vim.deep_equal(readlines(base .. "/env.log"), { "prompt=0" }),
	readlines(base .. "/env.log")
)
local own_log = readlines(base .. "/own-ssh.log")
-- (git first runs an unknown ssh command with -G to detect its variant, hence "any line".)
local function logged(log, needle)
	for _, l in ipairs(log) do
		if l:find(needle, 1, true) then
			return true
		end
	end
	return false
end
check("core.sshCommand respected (not overridden)", logged(own_log, "own.git"), own_log)

-- The hung `ssh` (a child of git) is terminated with it.
local pid = tonumber((ssh_log[1] or ""):match("^(%d+)"))
local gone = pid and vim.wait(3000, function()
	return vim.uv.kill(pid, 0) ~= 0
end, 50)
check("hung ssh child terminated", gone, pid)
local cached = check_mod.load()
check("result cached", cached and cached.plugins.hang and cached.plugins.hang.error == "timed out after 2 s", cached)

-- 2. GIT_SSH_COMMAND set by the user is left alone.
vim.env.GIT_SSH_COMMAND = user_ssh
result = run({ plug("hang", base .. "/hang") })
vim.env.GIT_SSH_COMMAND = nil
local user_log = readlines(base .. "/user-ssh.log")
check("user's GIT_SSH_COMMAND respected", logged(user_log, "hang.git"), user_log)
check(
	"user's ssh error reported",
	result and result.plugins.hang.error and not result.plugins.hang.error:find("timed out"),
	result and result.plugins.hang
)
check("PATH ssh not used then", #readlines(base .. "/ssh.log") == 1, readlines(base .. "/ssh.log"))

-- 3. At most `parallel` plugins at a time.
os.remove(base .. "/ssh.log")
check_mod.limits.parallel = 2
check_mod.limits.fetch = 1000
local hangs = {}
for i = 1, 3 do
	hangs[i] = plug("h" .. i, clone("h" .. i, "ssh://example.invalid/h" .. i .. ".git"))
end
local started_early
vim.defer_fn(function()
	started_early = #readlines(base .. "/ssh.log")
end, 600)
result, elapsed = run(hangs)
check("only 2 fetches started at first", started_early == 2, started_early)
check(("third fetch waited for a free slot (%.0f ms)"):format(elapsed), elapsed >= 1900 and elapsed < 5000, elapsed)
check(
	"all three timed out",
	result and result.plugins.h1.error and result.plugins.h2.error and result.plugins.h3.error,
	result
)
check("all three were started", #readlines(base .. "/ssh.log") == 3, readlines(base .. "/ssh.log"))
check_mod.limits.parallel = 8
check_mod.limits.fetch = 1500

-- 4. Panel: a hanging plugin shows an error, never "checking…" forever, and `c` works again.
local fake = { plug("ok", ok_path), plug("hang", base .. "/hang") }
vim.pack.get = function()
	return vim.deepcopy(fake)
end
local runs = 0
local real_run = check_mod.run
check_mod.run = function(...)
	runs = runs + 1
	return real_run(...)
end
local ui = require("pack_ui")
ui.setup({ config_dir = base })
ui.open()
local st = ui._state()
local function buf_lines()
	return vim.api.nvim_buf_get_lines(st.buf, 0, -1, false)
end
local function row(name)
	for _, l in ipairs(buf_lines()) do
		if l:find(" ● " .. name .. " ", 1, true) or l:find(" ○ " .. name .. " ", 1, true) then
			return l
		end
	end
	return ""
end
ui.actions.check()
check(
	"header shows progress while checking",
	buf_lines()[1]:find("checking for updates… 0/2", 1, true),
	buf_lines()[1]
)
ui.actions.check()
check("c ignored while a check runs", runs == 1, runs)
local done = vim.wait(6000, function()
	return not st.checking
end, 20)
check("panel check finished", done)
check("header counts the failure", buf_lines()[1]:find("last check: just now  · 1 failed", 1, true), buf_lines()[1])
check("hanging plugin row shows the error", row("hang"):find("check failed: timed out after 2 s", 1, true), row("hang"))
check("healthy plugin row shows its count", row("ok"):find("↑ 2 new commits", 1, true), row("ok"))
ui.actions.check()
check("c works again after a failed check", runs == 2 and st.checking == true, runs)
vim.wait(6000, function()
	return not st.checking
end, 20)
check("second check finished", not st.checking)
ui.close()

vim.fn.delete(base, "rf")
print(failures == 0 and "ALL PASSED" or (failures .. " FAILED"))
vim.cmd(failures == 0 and "qa!" or "cq!")

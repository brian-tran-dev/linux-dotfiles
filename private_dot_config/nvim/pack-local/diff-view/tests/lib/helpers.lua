-- Shared setup for diff-view tests: runtimepath, checks, throwaway git repos.
-- Load with: local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
-- Kept in lib/ so runners that glob tests/*.lua do not run it as a test.
local H = {}

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") -- tests/lib
H.plugin_root = vim.fn.fnamemodify(here, ":h:h")
local pack_local = vim.fn.fnamemodify(H.plugin_root, ":h")
vim.opt.runtimepath:append(pack_local .. "/core")
vim.opt.runtimepath:append(H.plugin_root)
vim.cmd("filetype on")
vim.o.swapfile = false
vim.o.shadafile = "NONE"

H.failures = 0
H.passed = 0
function H.check(name, cond, detail)
	if cond then
		H.passed = H.passed + 1
		print("ok   " .. name)
	else
		H.failures = H.failures + 1
		print("FAIL " .. name .. (detail ~= nil and ("\n     " .. vim.inspect(detail)) or ""))
	end
end

--- Run fn and record a failure (instead of aborting) when it errors.
function H.test(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if not ok then
		H.failures = H.failures + 1
		print("FAIL " .. name .. " (error)\n     " .. tostring(err))
	end
end

H.real_system = vim.system

---@return string stdout
function H.git(repo, args, env, stdin)
	local cmd = { "git", "-C", repo }
	vim.list_extend(cmd, args)
	local res = H.real_system(cmd, { env = env, text = true, stdin = stdin }):wait()
	assert(res.code == 0, table.concat(cmd, " ") .. "\n" .. (res.stderr or ""))
	return res.stdout
end

function H.author_env(name, t)
	local date = tostring(t or 1700000000) .. " +0000"
	name = name or "Tester"
	return {
		GIT_AUTHOR_NAME = name,
		GIT_AUTHOR_EMAIL = name:lower():gsub("%s", "") .. "@example.com",
		GIT_COMMITTER_NAME = name,
		GIT_COMMITTER_EMAIL = name:lower():gsub("%s", "") .. "@example.com",
		GIT_AUTHOR_DATE = date,
		GIT_COMMITTER_DATE = date,
	}
end

function H.new_repo()
	local repo = vim.fn.tempname()
	vim.fn.mkdir(repo, "p")
	H.git(repo, { "init", "-q", "-b", "main" })
	H.git(repo, { "config", "commit.gpgsign", "false" })
	return vim.uv.fs_realpath(repo)
end

function H.write(repo, rel, content)
	local path = repo .. "/" .. rel
	vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
	local f = assert(io.open(path, "wb"))
	f:write(content)
	f:close()
	return path
end

function H.read(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local s = f:read("*a")
	f:close()
	return s
end

--- Commit everything as `name` at time `t`; returns the full hash.
function H.commit(repo, msg, name, t)
	H.git(repo, { "add", "-A" })
	H.git(repo, { "commit", "-q", "--allow-empty", "-m", msg }, H.author_env(name, t))
	return vim.trim(H.git(repo, { "rev-parse", "HEAD" }))
end

--- Wait until cond() is truthy (processes events); returns cond's value.
function H.wait(ms, cond)
	local ok = vim.wait(ms or 2000, cond, 5)
	return ok
end

--- A child Neovim (embedded, headless) with this plugin on its runtimepath, for
--- behaviour that needs the real main loop: WinScrolled / CursorMoved firing on their
--- own, mouse wheel and click input. c.lua(code, ...) runs Lua there and returns its result;
--- c.input(keys), c.wheel(dir, row, col) and c.click(button, row, col) type into it; c.stop() ends it.
function H.child()
	local chan = vim.fn.jobstart({ vim.v.progpath, "--embed", "--headless", "--clean", "-n", "-i", "NONE" }, { rpc = true })
	assert(chan > 0, "could not start a child nvim")
	local c = {}
	function c.lua(code, ...)
		return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... })
	end
	--- Keys are handled by the child's main loop. After each one, wake the loop once
	--- more with nothing typed, as a real terminal does all the time (timers, replies,
	--- redraws): autocmds for changes made by other autocmds fire on that wake-up.
	local function settle()
		vim.wait(30)
		vim.rpcrequest(chan, "nvim_eval", "0")
		vim.wait(10)
	end
	function c.input(keys)
		vim.rpcrequest(chan, "nvim_input", keys)
		settle()
	end
	function c.wheel(dir, row, col)
		vim.rpcrequest(chan, "nvim_input_mouse", "wheel", dir, "", 0, row, col)
		settle()
	end
	--- Click `button` ("left" | "right") at screen `row`, `col` (0-based).
	function c.click(button, row, col)
		vim.rpcrequest(chan, "nvim_input_mouse", button, "press", "", 0, row, col)
		vim.rpcrequest(chan, "nvim_input_mouse", button, "release", "", 0, row, col)
		settle()
	end
	function c.stop()
		pcall(vim.fn.jobstop, chan)
	end
	c.lua("vim.opt.runtimepath:append(...); vim.opt.runtimepath:append(select(2, ...)); vim.o.swapfile = false", pack_local .. "/core", H.plugin_root)
	return c
end

function H.finish(label)
	print(("%s: %d passed, %d failed"):format(label or "tests", H.passed, H.failures))
	if H.failures > 0 then
		os.exit(1)
	end
	os.exit(0)
end

return H

-- Shared setup for git-lens tests: runtimepath, assertions, throwaway repos.
-- Loaded with dofile() from the *_spec.lua files; kept in lib/ so test runners
-- that glob tests/*.lua do not run it as a test.
local H = {}

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") -- tests/lib
H.plugin_root = vim.fn.fnamemodify(here, ":h:h")
local pack_local = vim.fn.fnamemodify(H.plugin_root, ":h")
vim.opt.runtimepath:append(pack_local .. "/core")
vim.opt.runtimepath:append(H.plugin_root)
vim.cmd("filetype on")

H.failures = 0
function H.check(name, cond, detail)
	if cond then
		print("ok   " .. name)
	else
		H.failures = H.failures + 1
		print("FAIL " .. name .. (detail ~= nil and ("\n     " .. vim.inspect(detail)) or ""))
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

function H.new_repo()
	local repo = vim.fn.tempname()
	vim.fn.mkdir(repo, "p")
	H.git(repo, { "init", "-q" })
	return vim.uv.fs_realpath(repo)
end

--- Commit everything in the repo as `name` at time `t`.
function H.commit(repo, msg, name, t)
	H.git(repo, { "add", "-A" })
	H.git(repo, { "commit", "-q", "-m", msg }, H.author_env(name, t))
	return vim.trim(H.git(repo, { "rev-parse", "HEAD" }))
end

--- Count (and optionally intercept) vim.system calls. `hook(cmd, opts, cb)` may
--- return a replacement object; otherwise the real process runs.
function H.spy_system(hook)
	local spy = { calls = {}, opts = {} }
	vim.system = function(cmd, opts, cb)
		spy.calls[#spy.calls + 1] = cmd
		spy.opts[#spy.opts + 1] = opts or {}
		if hook then
			local fake = hook(cmd, opts, cb)
			if fake then
				return fake
			end
		end
		return H.real_system(cmd, opts, cb)
	end
	function spy.count()
		return #spy.calls
	end
	--- git subcommands since call index `from` (exclusive).
	function spy.since(from)
		local out = {}
		for i = from + 1, #spy.calls do
			local cmd = spy.calls[i]
			local sub = "?"
			for j = 2, #cmd do
				if cmd[j - 1] ~= "-c" and cmd[j - 1] ~= "-C" and not cmd[j]:find("^%-") then
					sub = cmd[j]
					break
				end
			end
			out[#out + 1] = sub
		end
		return out
	end
	return spy
end

function H.finish(cleanup)
	for _, dir in ipairs(cleanup or {}) do
		vim.fn.delete(dir, "rf")
	end
	print(H.failures == 0 and "ALL PASSED" or (H.failures .. " FAILED"))
	vim.cmd(H.failures == 0 and "qa!" or "cq!")
end

return H

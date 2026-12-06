-- "Check for updates": fetch each plugin's remote and compare revisions.
-- Network access happens only when the user triggers it from the panel.
local cache = require("pack_local.cache")
local sanitize = require("pack_local.util").sanitize

local uv = vim.uv
local M = {}

local CACHE_KEY = "last_check.json"
local IS_WIN = vim.fn.has("win32") == 1
local BATCH_SSH = "ssh -oBatchMode=yes"

--- Time limits (ms) and parallelism; tests shorten them.
M.limits = {
	fetch = 60000, -- `git fetch` (network)
	git = 10000, -- local git commands
	kill_grace = 2000, -- after the SIGTERM of a timed-out command, SIGKILL whatever is left
	parallel = 8, -- plugins checked at the same time
}

---@class PackUiCheckEntry
---@field rev? string plugin revision the result was computed for (absent when vim.pack had none)
---@field behind? integer commits between `rev` and `target`
---@field target? string revision vim.pack would move to
---@field error? string why the check failed (sanitized, one line)

---@class PackUiCheckResult
---@field time integer unix seconds of the check
---@field plugins table<string, PackUiCheckEntry>

---@return PackUiCheckResult|nil
function M.load()
	local data = cache.read("pack-ui", CACHE_KEY)
	if not data then
		return nil
	end
	local ok, t = pcall(vim.json.decode, data)
	if ok and type(t) == "table" and type(t.plugins) == "table" then
		return t
	end
end

---@param result PackUiCheckResult
function M.save(result)
	cache.write("pack-ui", CACHE_KEY, vim.json.encode(result), 1024 * 1024)
end

--- One line of a git error for the panel: the "fatal:"/"error:" line if there is one, else the
--- first line. Control characters are stripped (it can contain text sent by the remote).
---@param err any
---@return string
local function short_error(err)
	local first
	for line in tostring(err or ""):gmatch("[^\r\n]+") do
		line = vim.trim(sanitize(line))
		local msg = line:match("^fatal:%s*(.+)") or line:match("^error:%s*(.+)")
		if msg then
			return msg:sub(1, 200)
		end
		if not first and line ~= "" then
			first = line
		end
	end
	return (first or "failed"):sub(1, 200)
end

-- Processes still running, so they can be stopped when Neovim exits.
local running = {} ---@type table<vim.SystemObj, true>

--- git runs in its own process group (`detach`), so signal the group: children such as ssh or a
--- remote helper would otherwise outlive it and keep its output pipes open.
---@param proc vim.SystemObj
---@param sig string
local function signal(proc, sig)
	if not IS_WIN and proc.pid then
		local ok, rc = pcall(uv.kill, -proc.pid, sig)
		if ok and rc == 0 then
			return
		end
	end
	pcall(proc.kill, proc, sig)
end

local cleanup_registered = false
local function register_cleanup()
	if cleanup_registered then
		return
	end
	cleanup_registered = true
	vim.api.nvim_create_autocmd("VimLeavePre", {
		group = vim.api.nvim_create_augroup("pack_ui_check", { clear = true }),
		callback = function()
			for proc in pairs(running) do
				signal(proc, "sigterm")
			end
		end,
	})
end

--- Run git asynchronously, with no terminal and no prompts. `cb(ok, stdout, err)` runs exactly
--- once on the main loop: when git exits, or after `opts.timeout` ms, when git and its children
--- are terminated. (vim.system reports an exit only once every pipe is closed, which a hung
--- child can delay forever, so the timeout is enforced here.)
---@param path string
---@param args string[]
---@param opts { timeout: integer, env: table<string, string> }
---@param cb fun(ok: boolean, out: string, err: string)
local function git(path, args, opts, cb)
	local done, exited = false, false
	local proc, timer
	local function complete(ok, out, err)
		if done then
			return
		end
		done = true
		if timer and not timer:is_closing() then
			timer:stop()
			timer:close()
		end
		vim.schedule(function()
			cb(ok, out, err)
		end)
	end
	if type(path) ~= "string" or path == "" then
		return complete(false, "", "plugin has no path")
	end
	local cmd = { "git", "-C", path }
	vim.list_extend(cmd, args)
	local spawned, res = pcall(vim.system, cmd, {
		text = true,
		env = opts.env,
		-- Own session and process group: no controlling terminal to prompt on, and the whole
		-- group can be stopped on timeout.
		detach = not IS_WIN,
	}, function(r)
		exited = true
		if proc then
			running[proc] = nil
		end
		if r.code == 0 and r.signal == 0 then
			complete(true, vim.trim(r.stdout or ""), "")
		else
			local err = vim.trim(r.stderr or "")
			complete(false, "", err ~= "" and err or ("git exited with code " .. r.code))
		end
	end)
	if not spawned then
		return complete(false, "", tostring(res))
	end
	proc = res
	if exited then
		return
	end
	running[proc] = true
	timer = assert(uv.new_timer())
	timer:start(opts.timeout, 0, function()
		if done then
			return
		end
		signal(proc, "sigterm") -- lets git remove its lock files
		complete(false, "", ("timed out after %d s"):format(math.ceil(opts.timeout / 1000)))
		local kill = assert(uv.new_timer())
		kill:start(M.limits.kill_grace, 0, function()
			kill:close()
			if not exited then
				signal(proc, "sigkill")
			end
		end)
	end)
end

--- Greatest tag satisfying a version range.
---@param tags string[]
---@param range vim.VersionRange
local function best_tag(tags, range)
	local best, best_v
	for _, tag in ipairs(tags) do
		local v = vim.version.parse(tag, { strict = false })
		if v and range:has(v) and (not best_v or v > best_v) then
			best, best_v = tag, v
		end
	end
	return best
end

--- Resolve the revision vim.pack would move to for this plugin.
---@param plug table vim.pack.get() entry
---@param run fun(args: string[], timeout: integer, cb: fun(ok: boolean, out: string, err: string))
---@param cb fun(target: string|nil, err: string|nil)
local function resolve_target(plug, run, cb)
	local version = plug.spec.version
	local t = M.limits.git
	if version == nil then
		return run({ "rev-parse", "refs/remotes/origin/HEAD" }, t, function(ok, out)
			cb(ok and out or nil, ok and nil or "no origin/HEAD")
		end)
	end
	if type(version) == "string" then
		return run({ "rev-parse", "--verify", "-q", "refs/remotes/origin/" .. version }, t, function(ok, out)
			if ok then
				return cb(out)
			end
			-- tag or commit: pinned, nothing newer to move to
			run({ "rev-parse", version .. "^{commit}" }, t, function(ok2, out2)
				cb(ok2 and out2 or nil, ok2 and nil or "unknown version " .. version)
			end)
		end)
	end
	-- vim.VersionRange
	run({ "tag", "--list" }, t, function(ok, out)
		if not ok then
			return cb(nil, "cannot list tags")
		end
		local tag = best_tag(vim.split(out, "\n", { trimempty = true }), version)
		if not tag then
			return cb(nil, "no tag matches range")
		end
		run({ "rev-parse", tag .. "^{commit}" }, t, function(ok2, out2)
			cb(ok2 and out2 or nil, ok2 and nil or "cannot resolve " .. tag)
		end)
	end)
end

--- Check one plugin. `done(entry)` is called exactly once, whatever happens: git errors, timeouts
--- and Lua errors in any step all end as `{ error = … }`.
---@param plug table vim.pack.get() entry
---@param done fun(entry: PackUiCheckEntry)
local function check_plugin(plug, done)
	local rev = type(plug) == "table" and type(plug.rev) == "string" and plug.rev or nil
	local finished = false
	local function finish(entry)
		if finished then
			return
		end
		finished = true
		entry.rev = rev
		done(entry)
	end
	local function fail(err)
		finish({ error = short_error(err) })
	end
	local env = { GIT_TERMINAL_PROMPT = "0" }
	-- git in the plugin's folder; an error in `cb` fails this plugin instead of stalling the run.
	local function run(args, timeout, cb)
		git(plug.path, args, { timeout = timeout, env = env }, function(ok, out, err)
			local cb_ok, cb_err = pcall(cb, ok, out, err)
			if not cb_ok then
				fail("internal error: " .. tostring(cb_err))
			end
		end)
	end
	local function fetch()
		run({ "fetch", "--quiet", "--tags", "--force", "origin" }, M.limits.fetch, function(ok, _, err)
			if not ok then
				return fail(err)
			end
			resolve_target(plug, run, function(target, terr)
				if not target then
					return fail(terr)
				end
				-- No recorded revision: count from what is checked out.
				run(
					{ "rev-list", "--count", (rev or "HEAD") .. ".." .. target },
					M.limits.git,
					function(ok2, out2, err2)
						if not ok2 then
							return fail(err2)
						end
						finish({ behind = tonumber(out2), target = target })
					end
				)
			end)
		end)
	end
	local ok, err = pcall(function()
		if vim.env.GIT_SSH_COMMAND or vim.env.GIT_SSH then
			return fetch() -- the user's ssh setup decides
		end
		-- BatchMode stops ssh from asking for passwords or host keys, unless the user
		-- configured their own ssh command (GIT_SSH_COMMAND would override it).
		run({ "config", "--get", "core.sshCommand" }, M.limits.git, function(configured)
			if not configured then
				env.GIT_SSH_COMMAND = BATCH_SSH
			end
			fetch()
		end)
	end)
	if not ok then
		fail("internal error: " .. tostring(err))
	end
end

---@param plug any
---@param i integer
---@return string
local function plugin_name(plug, i)
	if type(plug) == "table" and type(plug.spec) == "table" and type(plug.spec.name) == "string" then
		return plug.spec.name
	end
	return "#" .. i
end

--- Fetch every plugin (at most `limits.parallel` at a time) and count commits behind target.
--- `on_done` is always called once (scheduled), also when plugins fail, hang or raise errors.
---@param plugins table[] vim.pack.get() entries
---@param on_done fun(result: PackUiCheckResult)
---@param on_progress? fun(finished: integer, total: integer)
function M.run(plugins, on_done, on_progress)
	register_cleanup()
	local result = { time = os.time(), plugins = {} }
	local total, started, finished = #plugins, 0, 0
	local function complete()
		pcall(M.save, result)
		vim.schedule(function()
			on_done(result)
		end)
	end
	if total == 0 then
		return complete()
	end
	local start_next
	local function record(name, entry)
		result.plugins[name] = entry
		finished = finished + 1
		if on_progress then
			pcall(on_progress, finished, total)
		end
		if finished == total then
			complete()
		else
			start_next()
		end
	end
	start_next = function()
		while started < total and started - finished < M.limits.parallel do
			started = started + 1
			local plug = plugins[started]
			local name = plugin_name(plug, started)
			check_plugin(plug, function(entry)
				record(name, entry)
			end)
		end
	end
	start_next()
end

return M

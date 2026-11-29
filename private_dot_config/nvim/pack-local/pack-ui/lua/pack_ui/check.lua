-- "Check for updates": fetch each plugin's remote and compare revisions.
-- Network access happens only when the user triggers it from the panel.
local cache = require("pack_local.cache")

local M = {}

local CACHE_KEY = "last_check.json"

---@class PackUiCheckResult
---@field time integer unix seconds of the check
---@field plugins table<string, { behind?: integer, target?: string, error?: string }>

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

local function git(path, args, cb)
	local cmd = { "git", "-C", path }
	vim.list_extend(cmd, args)
	vim.system(cmd, { text = true }, function(res)
		vim.schedule(function()
			cb(res.code == 0, vim.trim(res.stdout or ""), res.stderr)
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
---@param cb fun(target: string|nil, err: string|nil)
local function resolve_target(plug, cb)
	local version = plug.spec.version
	if version == nil then
		return git(plug.path, { "rev-parse", "refs/remotes/origin/HEAD" }, function(ok, out)
			cb(ok and out or nil, ok and nil or "no origin/HEAD")
		end)
	end
	if type(version) == "string" then
		return git(plug.path, { "rev-parse", "--verify", "-q", "refs/remotes/origin/" .. version }, function(ok, out)
			if ok then
				return cb(out)
			end
			-- tag or commit: pinned, nothing newer to move to
			git(plug.path, { "rev-parse", version .. "^{commit}" }, function(ok2, out2)
				cb(ok2 and out2 or nil, ok2 and nil or "unknown version " .. version)
			end)
		end)
	end
	-- vim.VersionRange
	git(plug.path, { "tag", "--list" }, function(ok, out)
		if not ok then
			return cb(nil, "cannot list tags")
		end
		local tag = best_tag(vim.split(out, "\n", { trimempty = true }), version)
		if not tag then
			return cb(nil, "no tag matches range")
		end
		git(plug.path, { "rev-parse", tag .. "^{commit}" }, function(ok2, out2)
			cb(ok2 and out2 or nil, ok2 and nil or "cannot resolve " .. tag)
		end)
	end)
end

--- Fetch every plugin (in parallel) and count commits behind target.
---@param plugins table[] vim.pack.get() entries
---@param on_done fun(result: PackUiCheckResult)
function M.run(plugins, on_done)
	local result = { time = os.time(), plugins = {} }
	local pending = #plugins
	if pending == 0 then
		M.save(result)
		return on_done(result)
	end
	local function finish(name, entry)
		result.plugins[name] = entry
		pending = pending - 1
		if pending == 0 then
			M.save(result)
			on_done(result)
		end
	end
	for _, plug in ipairs(plugins) do
		local name = plug.spec.name
		git(plug.path, { "fetch", "--quiet", "--tags", "--force", "origin" }, function(ok, _, err)
			if not ok then
				return finish(name, { error = vim.trim(err or "fetch failed"):sub(1, 200) })
			end
			resolve_target(plug, function(target, terr)
				if not target then
					return finish(name, { error = terr })
				end
				git(plug.path, { "rev-list", "--count", plug.rev .. ".." .. target }, function(ok2, out2)
					finish(name, { behind = ok2 and tonumber(out2) or nil, target = target })
				end)
			end)
		end)
	end
end

return M

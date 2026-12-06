-- Bounded on-disk cache shared by pack-local plugins.
-- Location: stdpath("cache")/pack-local/<plugin>/  (dir 0700, files 0600)
-- Size is capped per plugin; least-recently-used entries are evicted first.
local uv = vim.uv
local M = {}

local DEFAULT_CAP = 20 * 1024 * 1024
-- Re-scan the folder at least this often, so writes from other Neovim
-- instances sharing the folder cannot push it far past the cap.
local RESCAN_EVERY = 64

local root_dir
local function root()
	root_dir = root_dir or vim.fs.joinpath(vim.fn.stdpath("cache"), "pack-local")
	return root_dir
end

local dirs = {} ---@type table<string, string> folders known to exist
-- Running size of each plugin's folder, so a write does not have to list it.
local usage = {} ---@type table<string, { total: integer, writes: integer }>

---@param plugin string
---@return string
function M.dir(plugin)
	local dir = dirs[plugin]
	if dir then
		return dir
	end
	assert(plugin:match("^[%w_%-]+$"), "invalid plugin name")
	dir = vim.fs.joinpath(root(), plugin)
	if not uv.fs_stat(dir) then
		vim.fn.mkdir(dir, "p", tonumber("700", 8))
	end
	dirs[plugin] = dir
	return dir
end

--- Keys must be filename-safe; hash anything else.
---@param key string
---@return string
local function file_for(plugin, key)
	if not key:match("^[%w_%-%.]+$") or #key > 120 then
		key = vim.fn.sha256(key)
	end
	return vim.fs.joinpath(M.dir(plugin), key)
end

---@param plugin string
---@param key string
---@return string|nil
function M.read(plugin, key)
	local path = file_for(plugin, key)
	local fd = uv.fs_open(path, "r", 0)
	if not fd then
		return nil
	end
	local stat = uv.fs_fstat(fd)
	local data = stat and uv.fs_read(fd, stat.size, 0) or nil
	uv.fs_close(fd)
	if data then
		-- Touch mtime so LRU eviction keeps recently used entries.
		local now = os.time()
		uv.fs_utime(path, now, now)
	end
	return data
end

--- Scan the plugin's folder and trim it to `cap`, oldest entries first.
---@param plugin string
function M.evict(plugin, cap)
	cap = cap or DEFAULT_CAP
	local dir = M.dir(plugin)
	local entries, total = {}, 0
	for name, kind in vim.fs.dir(dir) do
		if kind == "file" then
			local path = vim.fs.joinpath(dir, name)
			local st = uv.fs_stat(path)
			if st then
				entries[#entries + 1] = { path = path, size = st.size, mtime = st.mtime.sec }
				total = total + st.size
			end
		end
	end
	if total > cap then
		table.sort(entries, function(a, b)
			return a.mtime < b.mtime
		end)
		for _, e in ipairs(entries) do
			if total <= cap then
				break
			end
			uv.fs_unlink(e.path)
			total = total - e.size
		end
	end
	usage[plugin] = { total = total, writes = 0 }
end

---@param plugin string
---@param key string
---@param data string
---@param cap? integer bytes, default 20 MB
function M.write(plugin, key, data, cap)
	cap = cap or DEFAULT_CAP
	local path = file_for(plugin, key)
	local tmp = path .. ".tmp"
	local fd = uv.fs_open(tmp, "w", tonumber("600", 8))
	if not fd then
		-- The folder may have been deleted behind our back: recreate it once.
		dirs[plugin], usage[plugin] = nil, nil
		path = file_for(plugin, key)
		tmp = path .. ".tmp"
		fd = uv.fs_open(tmp, "w", tonumber("600", 8))
		if not fd then
			return false
		end
	end
	local ok = uv.fs_write(fd, data, 0)
	uv.fs_close(fd)
	if not ok then
		uv.fs_unlink(tmp)
		return false
	end
	local old = uv.fs_stat(path)
	uv.fs_rename(tmp, path)

	local u = usage[plugin]
	if not u then
		M.evict(plugin, cap) -- first write this session: measure the folder
		return true
	end
	u.total = u.total - (old and old.size or 0) + #data
	u.writes = u.writes + 1
	if u.total > cap or u.writes >= RESCAN_EVERY then
		M.evict(plugin, cap)
	end
	return true
end

---@param plugin? string nil clears every pack-local cache
function M.clear(plugin)
	local target = plugin and vim.fs.joinpath(root(), plugin) or root()
	if uv.fs_stat(target) then
		vim.fn.delete(target, "rf")
	end
	if plugin then
		dirs[plugin], usage[plugin] = nil, nil
	else
		dirs, usage = {}, {}
	end
end

return M

-- Thin helpers around the built-in vim.pack plugin manager.
-- Every file in lua/plugins/ calls these, then configures its plugin with plain Lua.
local M = {}

local config_dir = vim.fn.stdpath("config")

---@alias PackSpec string|{ [1]: string, version?: string|vim.VersionRange, name?: string }

--- Normalize "owner/repo" or { "owner/repo", version = ... } into a vim.pack.Spec.
---@param spec PackSpec
---@return vim.pack.Spec
local function normalize(spec)
	if type(spec) == "string" then
		spec = { spec }
	end
	local src = spec.src or spec[1]
	if not src:find("://", 1, true) then
		src = "https://github.com/" .. src
	end
	return { src = src, version = spec.version, name = spec.name }
end

--- Install (if missing) and load plugins. Order of the list is the load order.
---@param specs PackSpec[]
function M.add(specs)
	local list = {}
	for _, spec in ipairs(specs) do
		list[#list + 1] = normalize(spec)
	end
	-- vim.g.pack_confirm = false skips the install prompt (used by headless tests).
	vim.pack.add(list, { confirm = vim.g.pack_confirm ~= false })
end

--- Make a plugin under pack-local/<name> available on 'runtimepath'.
---@param name string
function M.add_local(name)
	local path = vim.fs.joinpath(config_dir, "pack-local", name)
	if vim.uv.fs_stat(path) == nil then
		vim.notify("pack-local plugin not found: " .. name, vim.log.levels.ERROR)
		return
	end
	if not vim.tbl_contains(vim.opt.runtimepath:get(), path) then
		vim.opt.runtimepath:append(path)
		-- After startup, plugin/ files are not sourced automatically.
		if vim.v.vim_did_enter == 1 then
			for _, file in ipairs(vim.fn.globpath(path, "plugin/**/*.{lua,vim}", false, true)) do
				vim.cmd.source(vim.fn.fnameescape(file))
			end
		end
	end
end

--- Build hooks keyed by plugin name, run on install/update.
---@type table<string, fun(ev: { path: string, kind: string })>
local hooks = {}

---@param name string plugin name (repo name)
---@param fn fun(ev: { path: string, kind: string })
function M.on_change(name, fn)
	hooks[name] = fn
end

vim.api.nvim_create_autocmd("PackChanged", {
	group = vim.api.nvim_create_augroup("config_pack_hooks", { clear = true }),
	callback = function(ev)
		local data = ev.data
		if data.kind ~= "install" and data.kind ~= "update" then
			return
		end
		local hook = hooks[data.spec.name]
		if hook then
			local ok, err = pcall(hook, { path = data.path, kind = data.kind })
			if not ok then
				vim.notify(("build hook for %s failed: %s"):format(data.spec.name, err), vim.log.levels.ERROR)
			end
		end
	end,
})

--- Source every file in lua/plugins/ in alphabetical order.
function M.load_all()
	local dir = vim.fs.joinpath(config_dir, "lua", "plugins")
	local names = {}
	for name, kind in vim.fs.dir(dir) do
		if kind == "file" and name:sub(-4) == ".lua" then
			names[#names + 1] = name:sub(1, -5)
		end
	end
	table.sort(names)
	for _, name in ipairs(names) do
		local ok, err = pcall(require, "plugins." .. name)
		if not ok then
			vim.notify(("plugins/%s.lua failed: %s"):format(name, err), vim.log.levels.ERROR)
		end
	end
end

return M

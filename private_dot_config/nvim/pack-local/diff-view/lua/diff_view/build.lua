-- :DiffViewBuild — compile the Rust core offline into a temporary directory, copy only
-- the stripped library into lib/, and delete the temporary directory whether the
-- build succeeds or fails. Never creates a target/ folder under the config.
local cffi = require("diff_view.engine.ffi")
local uv = vim.uv

local M = {}

local running = false

local function sanitize(s)
	local ok, util = pcall(require, "pack_local.util")
	return ok and util.sanitize(s) or s
end

---@param on_done? fun(ok: boolean, msg: string)
---@param quiet? boolean  no notifications (tests, bootstrap)
function M.build(on_done, quiet)
	local function finish(ok, msg)
		running = false
		if not quiet then
			vim.notify("diff-view: " .. msg, ok and vim.log.levels.INFO or vim.log.levels.ERROR)
		end
		if on_done then
			on_done(ok, msg)
		end
	end
	if running then
		return finish(false, "a build is already running")
	end
	if vim.fn.executable("cargo") ~= 1 then
		return finish(false, "cargo not found in PATH")
	end
	running = true
	local root = cffi.root
	local tmp = vim.fn.tempname() .. "-diff-view-build"
	vim.fn.mkdir(tmp, "p", tonumber("700", 8))
	local function cleanup()
		vim.fn.delete(tmp, "rf")
	end
	if not quiet then
		vim.notify("diff-view: building Rust core…")
	end
	local ok_spawn, err_spawn = pcall(vim.system, {
		"cargo",
		"build",
		"--release",
		"--offline",
		"--locked",
		"--manifest-path",
		root .. "/rust/Cargo.toml",
	}, { env = { CARGO_TARGET_DIR = tmp }, text = true }, function(res)
		vim.schedule(function()
			if res.code ~= 0 then
				cleanup()
				local err = sanitize((res.stderr or ""):sub(-2000))
				return finish(false, "build failed:\n" .. err)
			end
			local built = tmp .. "/release/" .. cffi.lib_name
			local libdir = root .. "/lib"
			vim.fn.mkdir(libdir, "p")
			local dest = libdir .. "/" .. cffi.lib_name
			local staging = dest .. ".new"
			local ok, err = uv.fs_copyfile(built, staging)
			if ok then
				uv.fs_chmod(staging, tonumber("644", 8))
				ok, err = uv.fs_rename(staging, dest)
			end
			uv.fs_unlink(staging)
			cleanup()
			if not ok then
				return finish(false, "could not install library: " .. tostring(err))
			end
			local note = cffi.loaded() and " (restart Neovim to load the new build)" or ""
			finish(true, "built " .. dest .. note)
		end)
	end)
	if not ok_spawn then
		cleanup()
		finish(false, "could not start cargo: " .. tostring(err_spawn))
	end
end

--- Synchronous build for scripts (bootstrap): returns ok, message.
function M.build_sync(timeout_ms)
	local result
	M.build(function(ok, msg)
		result = { ok, msg }
	end, true)
	vim.wait(timeout_ms or 600000, function()
		return result ~= nil
	end, 100)
	if not result then
		return false, "build timed out"
	end
	return result[1], result[2]
end

return M

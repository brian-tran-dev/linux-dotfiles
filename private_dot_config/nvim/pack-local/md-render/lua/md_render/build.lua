-- :MdRenderBuild — compile the Rust core offline into a temporary directory,
-- copy only the stripped library into lib/, and delete the temporary directory
-- whether the build succeeds or fails.
local backend = require("md_render.backend")
local util = require("pack_local.util")
local uv = vim.uv

local M = {}

local running = false

---@param on_done? fun(ok: boolean, msg: string)
function M.build(on_done)
	local function finish(ok, msg)
		running = false
		vim.notify("md-render: " .. msg, ok and vim.log.levels.INFO or vim.log.levels.ERROR)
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
	local root = backend.root
	local tmp = vim.fn.tempname() .. "-md-render-build"
	vim.fn.mkdir(tmp, "p", tonumber("700", 8))
	local function cleanup()
		vim.fn.delete(tmp, "rf")
	end
	vim.notify("md-render: building Rust core…")
	vim.system({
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
				local err = util.sanitize((res.stderr or ""):sub(-2000))
				return finish(false, "build failed:\n" .. err)
			end
			local built = tmp .. "/release/" .. backend.lib_name
			local libdir = root .. "/lib"
			vim.fn.mkdir(libdir, "p")
			local dest = libdir .. "/" .. backend.lib_name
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
			local note = backend.loaded() and " (restart Neovim to load the new build)" or ""
			finish(true, "built " .. dest .. note)
		end)
	end)
end

return M

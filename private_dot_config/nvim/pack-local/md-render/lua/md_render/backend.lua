-- Chooses the Rust core (LuaJIT FFI) when lib/ has a compatible build, otherwise
-- the pure-Lua twins. Both return identical flat integer lists.
local M = {}

local root = debug.getinfo(1, "S").source:sub(2):match("^(.*)/lua/md_render/backend%.lua$")
M.root = root

local function lib_name()
	local sys = vim.uv.os_uname().sysname
	if sys == "Darwin" then
		return "libmd_render_core.dylib"
	elseif sys:match("Windows") then
		return "md_render_core.dll"
	end
	return "libmd_render_core.so"
end
M.lib_name = lib_name()
M.lib_path = root .. "/lib/" .. M.lib_name

local ABI = 1
local ffi, lib -- lib: nil = not tried, false = unavailable
local forced -- "lua" | "rust" | nil

local function load_lib()
	if lib ~= nil then
		return lib
	end
	lib = false
	local ok
	ok, ffi = pcall(require, "ffi")
	if not ok or not vim.uv.fs_stat(M.lib_path) then
		return lib
	end
	pcall(ffi.cdef, [[
		uint32_t mdr_abi_version(void);
		int64_t mdr_scan(const char *text, size_t len, int32_t *out, size_t cap);
		int64_t mdr_table(const char *text, size_t len, int32_t mode, int32_t icon_w, int32_t *out, size_t cap);
		int64_t mdr_links(const char *text, size_t len, int32_t *out, size_t cap);
		int64_t mdr_width(const char *text, size_t len, int32_t mode);
	]])
	local okl, l = pcall(ffi.load, M.lib_path)
	if okl and l.mdr_abi_version() == ABI then
		lib = l
	end
	return lib
end

local buf, cap = nil, 0
local function ensure(n)
	if n > cap then
		cap = math.max(n, cap * 2, 4096)
		buf = ffi.new("int32_t[?]", cap)
	end
end

-- Call an FFI function that fills buf; grows the buffer when asked to.
local function fill(fn)
	ensure(4096)
	local n = tonumber(fn(buf, cap))
	if n < 0 then
		if n < -2 ^ 52 then -- i64::MIN: invalid arguments
			error("md_render core: invalid arguments")
		end
		ensure(-n)
		n = tonumber(fn(buf, cap))
	end
	local out = {}
	for k = 0, n - 1 do
		out[k + 1] = buf[k]
	end
	return out
end

local scan_lua = require("md_render.scan")
local table_lua = require("md_render.tablecore")

--- "rust" or "lua"
function M.name()
	if forced then
		return forced
	end
	return load_lib() and "rust" or "lua"
end

--- Force a backend (tests): "lua", "rust" or nil for automatic.
function M.force(name)
	forced = name
	if name == "rust" then
		assert(load_lib(), "Rust library not available at " .. M.lib_path)
	end
end

local function use_rust()
	if forced then
		return forced == "rust" and load_lib()
	end
	return load_lib()
end

---@param lines string[]
function M.scan(lines)
	local l = use_rust()
	if l then
		local text = table.concat(lines, "\n")
		return fill(function(out, c)
			return l.mdr_scan(text, #text, out, c)
		end)
	end
	return scan_lua.scan(lines)
end

---@param rows string[]
function M.table(rows, mode, icon_w)
	local l = use_rust()
	if l then
		local text = table.concat(rows, "\n")
		return fill(function(out, c)
			return l.mdr_table(text, #text, mode, icon_w, out, c)
		end)
	end
	return table_lua.measure(rows, mode, icon_w)
end

---@param line string
function M.links(line)
	local l = use_rust()
	if l then
		return fill(function(out, c)
			return l.mdr_links(line, #line, out, c)
		end)
	end
	return table_lua.links(line)
end

--- Concealed width of an inline string (tests / diagnostics).
function M.width(s, mode)
	local l = use_rust()
	if l then
		return tonumber(l.mdr_width(s, #s, mode))
	end
	return require("md_render.inline").width(s, mode)
end

--- True once a library has been loaded into this process (rebuilds need a restart).
function M.loaded()
	return lib and true or false
end

return M

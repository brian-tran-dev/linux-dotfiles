-- Headless tests for pack-local/core: nvim --clean --headless -l pack-local/core/tests/test_core.lua
-- Uses a temporary cache folder; the real ~/.cache is never touched.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
package.path = root .. "/lua/?.lua;" .. package.path

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
vim.env.XDG_CACHE_HOME = tmp
assert(vim.startswith(vim.fn.stdpath("cache"), tmp), "stdpath('cache') did not follow XDG_CACHE_HOME")

local util = require("pack_local.util")
local cache = require("pack_local.cache")

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
	else
		failed = failed + 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end

-- sanitize ---------------------------------------------------------------------
test("sanitize keeps clean text as the same string", function()
	local s = "plain text\twith tab\nand newline"
	assert(util.sanitize(s) == s)
end)

test("sanitize strips escapes and control characters", function()
	assert(util.sanitize("a\27[31mred\27[0m b\27]0;title\7c\1d") == "ared bcd")
end)

-- debounce ---------------------------------------------------------------------
test("debounce runs once with the last arguments", function()
	local calls, last = 0, nil
	local call = util.debounce(20, function(x)
		calls = calls + 1
		last = x
	end)
	call(1)
	call(2)
	call(3)
	vim.wait(200, function()
		return calls > 0
	end)
	vim.wait(50)
	assert(calls == 1, "calls=" .. calls)
	assert(last == 3, "last=" .. tostring(last))
end)

test("cancel stops a pending call", function()
	local calls = 0
	local call, cancel = util.debounce(20, function()
		calls = calls + 1
	end)
	call()
	cancel()
	vim.wait(100)
	assert(calls == 0)
end)

test("close stops pending calls and ignores later ones", function()
	local calls = 0
	local call, _, close = util.debounce(20, function()
		calls = calls + 1
	end)
	call()
	close()
	close() -- idempotent
	call()
	vim.wait(100)
	assert(calls == 0)
end)

test("close releases what the callback captures", function()
	local weak = setmetatable({}, { __mode = "v" })
	do
		local state = { big = string.rep("x", 1024) }
		weak[1] = state
		local call, _, close = util.debounce(10, function()
			return state
		end)
		call()
		close()
	end
	vim.wait(50) -- let libuv finish closing the handle
	collectgarbage()
	collectgarbage()
	assert(weak[1] == nil, "captured state is still alive after close()")
end)

-- cache ------------------------------------------------------------------------
local function folder_size(plugin)
	local total = 0
	for name, kind in vim.fs.dir(cache.dir(plugin)) do
		if kind == "file" then
			total = total + vim.uv.fs_stat(vim.fs.joinpath(cache.dir(plugin), name)).size
		end
	end
	return total
end

test("write then read round-trips, odd keys are hashed", function()
	assert(cache.write("t1", "simple-key", "hello"))
	assert(cache.read("t1", "simple-key") == "hello")
	assert(cache.write("t1", "key with spaces/and slashes", "x"))
	assert(cache.read("t1", "key with spaces/and slashes") == "x")
	assert(cache.read("t1", "missing") == nil)
end)

test("files are private", function()
	cache.write("t2", "k", "v")
	local mode = vim.uv.fs_stat(vim.fs.joinpath(cache.dir("t2"), "k")).mode % 512
	assert(mode == tonumber("600", 8), ("mode %o"):format(mode))
end)

test("folder stays under the cap, oldest entries go first", function()
	local cap = 10 * 1024
	local chunk = string.rep("y", 1024)
	for i = 1, 30 do
		cache.write("t3", "e" .. i, chunk, cap)
		-- distinct mtimes so the LRU order is deterministic
		local p = vim.fs.joinpath(cache.dir("t3"), "e" .. i)
		vim.uv.fs_utime(p, 1000 + i, 1000 + i)
	end
	assert(folder_size("t3") <= cap, "size " .. folder_size("t3"))
	assert(cache.read("t3", "e30") ~= nil, "newest entry was evicted")
	assert(cache.read("t3", "e1") == nil, "oldest entry survived")
end)

test("writes under the cap do not list the folder", function()
	local listings = 0
	local orig = vim.fs.dir
	vim.fs.dir = function(...)
		listings = listings + 1
		return orig(...)
	end
	cache.write("t4", "first", "a") -- first write measures the folder once
	for i = 1, 20 do
		cache.write("t4", "k" .. i, "data")
	end
	vim.fs.dir = orig
	assert(listings == 1, "folder listed " .. listings .. " times")
end)

test("overwriting an entry does not inflate the running total", function()
	local cap = 4096
	for _ = 1, 100 do
		cache.write("t5", "same", string.rep("z", 1000), cap)
	end
	assert(cache.read("t5", "same") ~= nil, "entry evicted by a phantom total")
end)

test("clear removes the folder and writes recreate it", function()
	cache.write("t6", "k", "v")
	cache.clear("t6")
	assert(vim.uv.fs_stat(vim.fs.joinpath(tmp, "nvim", "pack-local", "t6")) == nil)
	assert(cache.write("t6", "k", "v2"))
	assert(cache.read("t6", "k") == "v2")
end)

test("a folder deleted behind our back is recreated on write", function()
	cache.write("t7", "k", "v")
	vim.fn.delete(cache.dir("t7"), "rf")
	assert(cache.write("t7", "k", "again"))
	assert(cache.read("t7", "k") == "again")
end)

vim.fn.delete(tmp, "rf")
print(("core: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end

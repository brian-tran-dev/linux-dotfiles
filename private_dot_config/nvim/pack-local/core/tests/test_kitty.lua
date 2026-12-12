-- Headless tests for the shared Kitty graphics transport (no terminal: commands go to a
-- capture sink): nvim --clean --headless -l pack-local/core/tests/test_kitty.lua
-- diff-view's tests/test_kitty.lua covers detection replies, temp-file pruning and the
-- cell-size polling through diff-view's binding; these cover what callers share.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
package.path = root .. "/lua/?.lua;" .. package.path
local kitty = require("pack_local.kitty")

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

local sent = {}
kitty._set_sink(function(cmds)
	vim.list_extend(sent, cmds)
end)

test("placeholder lines: one cell per column with row and column diacritics", function()
	local lines = kitty.placeholder_lines(1, 3)
	assert(#lines == 3)
	for r = 1, 3 do
		assert(vim.startswith(lines[r], kitty.PLACEHOLDER), "row " .. r)
		assert(vim.fn.strchars(lines[r]) == 3, "placeholder + row + column marks")
	end
	assert(lines[1] ~= lines[2], "rows differ")
	assert(kitty.placeholder_lines(1, kitty.MAX_CELLS + 1) == nil, "too tall")
end)

test("id colour carries the 24-bit id", function()
	assert(kitty.id_color(0x123456) == "#123456")
end)

test("inline transmit: base64 chunks with a virtual placement", function()
	local cmds = kitty.transmit_commands(77, string.rep("\0", 4 * 2 * 3), 2, 3, 1, 3, "direct")
	assert(cmds[1]:find("a=T,U=1,i=77,f=32,s=2,v=3,c=1,r=3", 1, true), cmds[1])
	assert(cmds[1]:find("t=d", 1, true))
end)

test("temp-file transmit: a file named for the protocol, owned by pack-local", function()
	local cmds = kitty.transmit_commands(78, string.rep("\0", 4), 1, 1, 1, 1, "file")
	assert(cmds[1]:find("t=t", 1, true), cmds[1])
	local path = vim.base64.decode(cmds[1]:match(";([^\27]*)"))
	assert(path:find("tty-graphics-protocol-packlocal-", 1, true), path)
	kitty._prune(true)
	assert(vim.uv.fs_stat(path) == nil, "removed")
end)

test("a caller forcing cells does not change what others get", function()
	kitty._reset("kitty", "file")
	assert(kitty.resolve("cells") == "cells")
	assert(kitty.status() == "kitty", "shared state untouched")
	assert(kitty.resolve() == "kitty")
end)

test("auto in a headless Neovim: cells, with the reason", function()
	kitty._reset("unknown")
	assert(kitty.resolve() == "cells")
	local _, reason = kitty.status()
	assert(reason and reason:find("terminal UI", 1, true), reason)
	assert(kitty.describe("scrollbar"):find("^scrollbar: block characters"), kitty.describe("scrollbar"))
end)

test("cell size: a caller's option first, else measured", function()
	kitty._set_measure(function()
		return { w = 9, h = 18 }
	end)
	local c = kitty.cell_size({ 12, 30 })
	assert(c.w == 12 and c.h == 30)
	c = kitty.cell_size()
	assert(c.w == 9 and c.h == 18)
end)

test("delete only our own images", function()
	sent = {}
	kitty._reset("kitty", "direct")
	kitty.transmit(90, string.rep("\0", 4), 1, 1, 1, 1)
	sent = {}
	kitty.delete({ 90, 91 })
	assert(#sent == 1 and sent[1]:find("i=90", 1, true), vim.inspect(sent))
end)

print(("core kitty: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end

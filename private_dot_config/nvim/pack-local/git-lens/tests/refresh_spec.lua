-- Run: XDG_CACHE_HOME=$(mktemp -d) nvim --clean --headless -l pack-local/git-lens/tests/refresh_spec.lua
-- When git runs (and when it must not), remapping edits, stale rows, attach/detach.
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local check = H.check
local api = vim.api
local ZERO = require("git_lens.format").ZERO
vim.o.lines, vim.o.columns = 40, 120

local now = os.time()
local repo = H.new_repo()
local outside = vim.fn.tempname()
vim.fn.mkdir(outside, "p")
local function write(name, lines)
	vim.fn.writefile(lines, repo .. "/" .. name)
end
local sample = {
	"local function a()",
	"  return 1",
	"end",
	"",
	"local function b()",
	"  local x = 1",
	"  return x",
	"end",
}
write("sample.lua", sample)
write("stale.lua", sample)
write("other.lua", { "local o = 1", "return o" })
write("hidden.lua", { "return 'hidden'" })
H.commit(repo, "initial version", "Alice", now - 10 * 86400)
local tweaked = vim.deepcopy(sample)
tweaked[6] = "  local x = 2"
write("sample.lua", tweaked)
write("stale.lua", tweaked)
H.commit(repo, "tweak b", "Bob", now - 2 * 3600)

-- Spy on processes; while `hold` is set, blame/cat-file processes are faked and kept pending.
local hold, held = false, {}
local spy = H.spy_system(function(cmd, _, cb)
	if hold and (vim.list_contains(cmd, "blame") or vim.list_contains(cmd, "cat-file")) then
		local fake = { cmd = cmd, cb = cb }
		function fake:kill(sig)
			self.killed = sig
		end
		held[#held + 1] = fake
		return fake
	end
end)

-- Count debounce timers closed.
local util = require("pack_local.util")
local closes = 0
local orig_debounce = util.debounce
util.debounce = function(ms, fn)
	local call, cancel, close = orig_debounce(ms, fn)
	return call, cancel, function()
		closes = closes + 1
		close()
	end
end

local lens = require("git_lens")
local blame = require("git_lens.blame")
lens.setup({ debounce_ms = 20 })

local function st(buf)
	return lens._debug(buf).state
end
local function is_ready(buf)
	local s = st(buf)
	return s ~= nil and s.blame ~= nil and s.tick == api.nvim_buf_get_changedtick(buf) and s.loading == nil
end
local function wait_ready(buf)
	return vim.wait(5000, function()
		return is_ready(buf)
	end, 5)
end
local function changed(buf)
	api.nvim_exec_autocmds("TextChanged", { buffer = buf })
	return wait_ready(buf)
end
local function edit(path)
	vim.cmd("edit " .. vim.fn.fnameescape(path))
	return api.nvim_get_current_buf()
end
local function sorted(t)
	t = vim.deepcopy(t)
	table.sort(t)
	return t
end
local function undo_break(buf)
	vim.bo[buf].undolevels = vim.bo[buf].undolevels
end
local function head_of()
	return vim.trim(H.git(repo, { "rev-parse", "HEAD" }))
end

-- 1. Open: one HEAD check and one blame; edits run no process at all.
local n0 = spy.count()
local buf = edit(repo .. "/sample.lua")
check("initial blame", wait_ready(buf))
check("initial processes: rev-parse, blame, cat-file", vim.deep_equal(sorted(spy.since(n0)), { "blame", "cat-file", "rev-parse" }),
	spy.since(n0))
local base = st(buf).base.lines
local n1 = spy.count()
for i = 1, 5 do
	undo_break(buf)
	api.nvim_buf_set_lines(buf, i, i, false, { "-- edit " .. i })
	changed(buf)
	api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
end
api.nvim_exec_autocmds("TextChangedI", { buffer = buf })
wait_ready(buf)
check("5 edits spawn no process", spy.count() == n1, spy.since(n1))

-- 2. Remap: inserted/changed lines uncommitted, others keep their commit at shifted rows.
local lines = st(buf).blame.lines
check("inserted lines uncommitted", lines[2] == ZERO and lines[6] == ZERO and #lines == 13, lines)
check("other lines shifted", lines[1] == base[1] and lines[7] == base[2] and lines[13] == base[8], lines)
undo_break(buf)
api.nvim_buf_set_lines(buf, 0, 1, false, {}) -- delete the first line
changed(buf)
lines = st(buf).blame.lines
check("delete shifts up", #lines == 12 and lines[1] == ZERO and lines[6] == base[2], lines)
undo_break(buf)
api.nvim_buf_set_lines(buf, 10, 11, false, { "  return x + 1" }) -- HEAD line 7
changed(buf)
lines = st(buf).blame.lines
check("changed line uncommitted", lines[11] == ZERO and lines[10] == base[6] and lines[12] == base[8], lines)
check("block header shows uncommitted", vim.iter(lens._debug(buf).blocks):any(function(b)
	return b.lines[1] == "You • Uncommitted changes"
end), lens._debug(buf).blocks)
while vim.fn.undotree().seq_cur > 0 do
	vim.cmd("silent undo")
end
check("undo restored HEAD text", vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), tweaked))
changed(buf)
lines = st(buf).blame.lines
check("undo back to HEAD: nothing uncommitted", vim.deep_equal(lines, base) and not vim.list_contains(lines, ZERO), lines)
check("no process for remaps", spy.count() == n1, spy.since(n1))

-- 3. HEAD changes: re-blame on FocusGained, BufWritePost and BufEnter.
api.nvim_buf_set_lines(buf, 1, 2, false, { "  return 99" })
vim.cmd("silent write")
changed(buf)
check("saved change still uncommitted", st(buf).blame.lines[2] == ZERO)
vim.wait(100) -- the BufWritePost check (HEAD unchanged) settles
local carol = H.commit(repo, "carol commits 99", "Carol", now - 3600)
n0 = spy.count()
api.nvim_exec_autocmds("FocusGained", {})
check("FocusGained re-blames new HEAD", vim.wait(5000, function()
	return is_ready(buf) and st(buf).blame.lines[2] == carol
end, 5), st(buf).blame.lines)
check("FocusGained processes", vim.deep_equal(sorted(spy.since(n0)), { "blame", "cat-file", "rev-parse" }), spy.since(n0))

api.nvim_buf_set_lines(buf, 6, 7, false, { "  return x * 2" })
changed(buf)
n0 = spy.count()
vim.cmd("silent write") -- BufWritePost: HEAD unchanged -> only rev-parse
check("blame current right after a write (tick bump remapped)", is_ready(buf))
vim.wait(150)
check("write with same HEAD: only rev-parse", vim.deep_equal(spy.since(n0), { "rev-parse" }), spy.since(n0))
local dave = H.commit(repo, "dave doubles", "Dave", now - 1800)
api.nvim_exec_autocmds("BufWritePost", { buffer = buf })
check("BufWritePost re-blames new HEAD", vim.wait(5000, function()
	return is_ready(buf) and st(buf).blame.lines[7] == dave
end, 5), st(buf).blame.lines)

api.nvim_buf_set_lines(buf, 3, 4, false, { "-- erin" })
vim.cmd("silent write")
vim.wait(100)
local erin = H.commit(repo, "erin comments", "Erin", now - 900)
vim.cmd("enew")
vim.cmd("buffer " .. buf)
check("BufEnter re-checks HEAD", vim.wait(5000, function()
	return is_ready(buf) and st(buf).blame.lines[4] == erin
end, 5), st(buf).blame.lines)

-- 4. Outside a repo: one rev-parse, then nothing on edits or BufEnter; retried on FocusGained.
vim.fn.writefile({ "local function z()", "end" }, outside .. "/z.lua")
vim.fn.writefile({ "return 1" }, outside .. "/y.lua")
n0 = spy.count()
local zbuf = edit(outside .. "/z.lua")
check("non-repo detected", vim.wait(2000, function()
	return st(zbuf) and st(zbuf).status == "norepo"
end, 5))
check("non-repo: one rev-parse", vim.deep_equal(spy.since(n0), { "rev-parse" }), spy.since(n0))
n0 = spy.count()
for i = 1, 5 do
	api.nvim_buf_set_lines(zbuf, 0, 0, false, { "-- " .. i })
	api.nvim_exec_autocmds("TextChanged", { buffer = zbuf })
end
vim.cmd("enew")
vim.cmd("buffer " .. zbuf)
vim.wait(150)
local ybuf = edit(outside .. "/y.lua")
vim.wait(150)
check("non-repo: edits, BufEnter and a sibling file spawn nothing", spy.count() == n0 and st(ybuf).status == "norepo",
	spy.since(n0))
check("non-repo renders nothing", #lens._debug(zbuf).blocks == 0 and #lens._debug(zbuf).current == 0)
api.nvim_exec_autocmds("FocusGained", {})
vim.wait(150)
check("non-repo retried on FocusGained", vim.deep_equal(spy.since(n0), { "rev-parse" }), spy.since(n0))

-- 5. Untracked file in the repo: nothing on edits or BufEnter; retried on BufWritePost.
write("new.lua", { "local function n()", "  return 0", "end" })
local nbuf = edit(repo .. "/new.lua")
check("untracked detected", vim.wait(2000, function()
	return st(nbuf) and st(nbuf).status == "untracked"
end, 5))
n0 = spy.count()
for i = 1, 5 do
	api.nvim_buf_set_lines(nbuf, 0, 0, false, { "-- " .. i })
	api.nvim_exec_autocmds("TextChanged", { buffer = nbuf })
end
vim.cmd("enew")
vim.cmd("buffer " .. nbuf)
vim.wait(150)
check("untracked: edits and BufEnter spawn nothing", spy.count() == n0, spy.since(n0))
H.commit(repo, "add new", "Alice", now - 600)
api.nvim_exec_autocmds("BufWritePost", { buffer = nbuf })
check("untracked retried on BufWritePost", vim.wait(5000, function()
	return st(nbuf).status == "ok" and is_ready(nbuf)
end, 5))
lines = st(nbuf).blame.lines
check("unsaved lines of the now-tracked file uncommitted", lines[1] == ZERO and lines[6] ~= ZERO and lines[6] ~= nil, lines)

-- 6. A superseded load is killed and its output is never parsed.
hold = true
local obuf = edit(repo .. "/other.lua")
check("load held", vim.wait(2000, function()
	return #held == 2
end, 5), #held)
-- HEAD moves on while that load is pending (the buffer keeps the old text).
write("other.lua", { "local o = 2", "return o" })
local frank = H.commit(repo, "frank", "Frank", now - 300)
hold = false
api.nvim_exec_autocmds("FocusGained", {})
check("newer load finished", vim.wait(5000, function()
	return is_ready(obuf) and st(obuf).id:find(frank, 1, true) ~= nil
end, 5))
check("superseded processes killed", held[1].killed ~= nil and held[2].killed ~= nil)
lines = st(obuf).blame.lines
check("buffer remapped onto the new HEAD", lines[1] == ZERO and lines[2] ~= ZERO and lines[2] ~= nil, lines)
local base_before = st(obuf).base
local parsed = 0
local orig_parse = blame.parse_incremental
blame.parse_incremental = function(...)
	parsed = parsed + 1
	return orig_parse(...)
end
local evil = ("e"):rep(40)
for _, fake in ipairs(held) do
	local out = vim.list_contains(fake.cmd, "blame") and (evil .. " 1 1 2\nauthor Evil\nsummary evil\nfilename other.lua\n")
		or "local o = 1\nreturn o\n"
	fake.cb({ code = 0, signal = 0, stdout = out, stderr = "" })
end
vim.wait(100)
blame.parse_incremental = orig_parse
check("superseded output ignored", parsed == 0 and st(obuf).base == base_before
	and not vim.list_contains(st(obuf).blame.lines, evil), { parsed = parsed })

-- 7. Rows are never taken from a stale table: no duplicate header before the remap.
local sbuf = edit(repo .. "/stale.lua")
local win = api.nvim_get_current_win()
api.nvim_win_set_cursor(win, { 8, 0 })
check("stale.lua ready", wait_ready(sbuf))
api.nvim_exec_autocmds("CursorMoved", { buffer = sbuf })
local function block_rows()
	local rows = {}
	for _, m in ipairs(lens._debug(sbuf).blocks) do
		rows[#rows + 1] = m.row
	end
	return rows
end
check("headers before edit", vim.deep_equal(block_rows(), { 0, 4 }), block_rows())
api.nvim_buf_set_lines(sbuf, 0, 0, false, { "-- inserted" }) -- no TextChanged yet
lens._internal.render_blocks(sbuf, win) -- a WinScrolled before the remap
lens._internal.render_current(sbuf, win)
check("no header placed from stale rows", vim.deep_equal(block_rows(), { 1, 5 }), block_rows())
check("remap scheduled by the render", wait_ready(sbuf))
check("headers after remap", vim.deep_equal(block_rows(), { 1, 5 }), block_rows())

-- 8. Growing past max_lines drops the marks; shrinking back restores them.
lens.setup({ debounce_ms = 20, max_lines = 12 })
local filler = {}
for i = 1, 10 do
	filler[i] = "-- filler " .. i
end
api.nvim_buf_set_lines(sbuf, -1, -1, false, filler)
api.nvim_exec_autocmds("TextChanged", { buffer = sbuf })
check("past max_lines: marks cleared", vim.wait(2000, function()
	local d = lens._debug(sbuf)
	return #d.blocks == 0 and #d.current == 0 and d.state.blame == nil
end, 5), lens._debug(sbuf))
api.nvim_buf_set_lines(sbuf, -11, -1, false, {})
check("back under max_lines: marks restored", changed(sbuf) and vim.deep_equal(block_rows(), { 1, 5 }), block_rows())
lens.setup({ debounce_ms = 20 })

-- 9. Detach closes both debounce timers.
local closes0 = closes
vim.cmd("bwipeout! " .. sbuf)
check("detach closes debounce timers", closes - closes0 == 2 and st(sbuf) == nil, closes - closes0)

-- 10. enable() attaches only buffers shown in a window; others attach on BufEnter.
lens.toggle()
local hbuf = vim.fn.bufadd(repo .. "/hidden.lua")
vim.fn.bufload(hbuf)
lens.toggle()
local cur = api.nvim_get_current_buf()
check("enable attaches shown buffer", st(cur) ~= nil and wait_ready(cur))
check("enable skips hidden buffer", st(hbuf) == nil)
vim.cmd("buffer " .. hbuf)
check("hidden buffer attaches on BufEnter", st(hbuf) ~= nil and wait_ready(hbuf))

-- 11. A new file attaches once written.
local fbuf = edit(repo .. "/brand_new.lua")
check("missing file not attached", st(fbuf) == nil)
api.nvim_buf_set_lines(fbuf, 0, -1, false, { "return 1" })
vim.cmd("silent write")
check("new file attached after write", vim.wait(2000, function()
	return st(fbuf) and st(fbuf).status == "untracked"
end, 5))

vim.system = H.real_system
H.finish({ repo, outside })

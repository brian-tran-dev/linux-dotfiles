-- Run: nvim --clean --headless -l pack-local/macro-slots/tests/test_typed_keys.lua
-- Drives an embedded Neovim over RPC with nvim_input, like a TUI, so key timeouts and
-- interrupts behave as when typing.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

local failures = 0
local function check(name, cond, detail)
	if cond then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. (detail ~= nil and ("\n     " .. vim.inspect(detail)) or ""))
	end
end

local chan = vim.fn.jobstart({ vim.v.progpath, "--embed", "--headless", "--clean", "-n" }, { rpc = true })
local function req(...)
	return vim.rpcrequest(chan, ...)
end
local function lua(code, ...)
	return req("nvim_exec_lua", code, { ... })
end
local function input(keys)
	req("nvim_input", keys)
end
--- Wait until the child has processed all typed keys.
local function settle()
	vim.wait(5000, function()
		local mode = req("nvim_get_mode")
		return not mode.blocking and req("nvim_eval", "getchar(1)") == 0
	end, 5)
end
local function lines()
	return req("nvim_buf_get_lines", 0, 0, -1, false)
end
local function reset(text)
	req("nvim_buf_set_lines", 0, 0, -1, false, text)
	req("nvim_win_set_cursor", 0, { 1, 0 })
end

lua(
	[[
	vim.opt.rtp:prepend(...)
	_G.notes = {}
	vim.notify = function(msg) table.insert(_G.notes, msg) end
	require("macro_slots").setup({ slots = { "a", "b", "c" }, lessNotifications = true })
]],
	root
)

-- `#` must not wait for 'timeoutlen' (it used to, because `##` was mapped).
local function hash_latency()
	local samples = {}
	for _ = 1, 3 do
		req("nvim_buf_set_lines", 0, 0, -1, false, { "foo bar foo" })
		req("nvim_win_set_cursor", 0, { 1, 8 })
		local t0 = vim.uv.hrtime()
		input("#")
		while req("nvim_win_get_cursor", 0)[2] ~= 0 do
		end
		samples[#samples + 1] = (vim.uv.hrtime() - t0) / 1e6
	end
	table.sort(samples)
	return samples[2]
end
local timeoutlen = req("nvim_get_option_value", "timeoutlen", {})
local idle = hash_latency()
check(("# idle answers at once (%.1f ms, timeoutlen %d)"):format(idle, timeoutlen), idle < timeoutlen / 4, idle)
input("q")
settle()
check("recording started", req("nvim_call_function", "reg_recording", {}) == "a")
local rec = hash_latency()
check(("# while recording answers at once (%.1f ms)"):format(rec), rec < timeoutlen / 4, rec)
input("q")
settle()

-- Typed recording: "## Heading" in insert mode, then an F9 breakpoint.
reset({ "x" })
input("q")
input("o## Heading<Esc>")
input("<F9>")
input("o2<Esc>")
input("q")
settle()
check(
	"typed macro recorded",
	req("nvim_call_function", "keytrans", { req("nvim_call_function", "getreg", { "a" }) })
		== "o##<Space>Heading<Esc><F9>o2<Esc>"
)
reset({ "x" })
input("Q")
settle()
check("first step plays the whole ## Heading line", vim.deep_equal(lines(), { "x", "## Heading" }), lines())
input("Q")
settle()
check("second step plays the rest", vim.deep_equal(lines(), { "x", "## Heading", "2" }), lines())
check("F9 unmapped after playback", req("nvim_call_function", "maparg", { "<F9>", "n" }) == "")

-- F9 outside macros does nothing.
req("nvim_set_vvar", "errmsg", "")
lua("_G.notes = {}")
input("<F9>")
settle()
check("F9 outside macros: no error", req("nvim_get_vvar", "errmsg") == "")
check("F9 outside macros: no notification", #lua("return _G.notes") == 0)

-- Ctrl-C during a long performance-mode run: options restored and F9 unmapped.
-- (A slow macro with a moderate count: with a huge count Ctrl-C lands while Neovim is still
-- queueing the copies, so nothing runs at all.)
lua([[
	vim.fn.setreg("a", "Ax\27:sleep 10m\r", "c")
	vim.o.eventignore = "BufEnter"
	vim.o.clipboard = "unnamed"
	vim.o.lazyredraw = false
]])
reset({ "" })
input("500Q")
vim.wait(300)
input("<C-c>")
settle()
local len = #lines()[1]
check("interrupted before the end", len > 0 and len < 500, len)
check("interrupt: F9 unmapped", req("nvim_call_function", "maparg", { "<F9>", "n" }) == "")
check(
	"interrupt: options restored",
	vim.deep_equal(
		lua("return { vim.o.eventignore, vim.o.clipboard, vim.o.lazyredraw }"),
		{ "BufEnter", "unnamed", false }
	),
	lua("return { vim.o.eventignore, vim.o.clipboard, vim.o.lazyredraw }")
)

vim.fn.jobstop(chan)
if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all typed-key tests passed")

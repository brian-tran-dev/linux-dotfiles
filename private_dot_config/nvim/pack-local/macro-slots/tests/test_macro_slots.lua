-- Run: nvim --clean --headless -l pack-local/macro-slots/tests/test_macro_slots.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)

local api = vim.api
local ms = require("macro_slots")

local notes = {}
vim.notify = function(msg, level)
	notes[#notes + 1] = { msg = msg, level = level }
end

-- Stub lualine: record every refresh request and the recording state at that moment.
local refreshes = {}
package.loaded["lualine"] = {
	refresh = function(opts)
		refreshes[#refreshes + 1] = { opts = opts, recording = vim.fn.reg_recording() }
	end,
}

local OPTS = { slots = { "a", "b", "c" }, lessNotifications = true, logLevel = vim.log.levels.INFO }
ms.setup(OPTS)

local failures = 0
local function eq(name, got, want)
	if not vim.deep_equal(got, want) then
		failures = failures + 1
		print(("FAIL %s\n  got:  %s\n  want: %s"):format(name, vim.inspect(got), vim.inspect(want)))
	else
		print("ok   " .. name)
	end
end

local function keys(k)
	api.nvim_feedkeys(api.nvim_replace_termcodes(k, true, false, true), "mxt", false)
end
local function lines()
	return api.nvim_buf_get_lines(0, 0, -1, false)
end
local function reset(text)
	api.nvim_buf_set_lines(0, 0, -1, false, text)
	api.nvim_win_set_cursor(0, { 1, 0 })
end
local function setmacro(reg, k)
	vim.fn.setreg(reg, api.nvim_replace_termcodes(k, true, true, true), "c")
end
local function mapped(lhs)
	return vim.fn.maparg(lhs, "n") ~= ""
end
local function macro(reg)
	return vim.fn.keytrans(vim.fn.getreg(reg))
end
local function last_note()
	return notes[#notes] and notes[#notes].msg
end

-- <F2> in a macro records what the breakpoint mapping and options look like during playback.
local seen = {}
vim.keymap.set("n", "<F2>", function()
	seen[#seen + 1] = {
		f9 = mapped("<F9>"),
		eventignore = vim.o.eventignore,
		lazyredraw = vim.o.lazyredraw,
		clipboard = vim.o.clipboard,
	}
end)

local ICON_SLOTS = "\243\176\131\189 "
local ICON_REC = "\239\128\189  "

eq("displaySlots initial", ms.displaySlots(), ICON_SLOTS .. "[a]bc")
eq("recordingStatus idle", ms.recordingStatus(), "")

-- The breakpoint key is not mapped outside macros (so `#` and F9 keep their meaning).
eq("no ## mapping", vim.fn.maparg("##", "n"), "")
eq("F9 unmapped when idle", mapped("<F9>"), false)

-- Record "A!<Esc>j" into slot a.
reset({ "one", "two", "three", "four" })
refreshes = {}
keys("q")
eq("recording into a", vim.fn.reg_recording(), "a")
eq("F9 mapped while recording", mapped("<F9>"), true)
eq("recordingStatus while recording", ms.recordingStatus(), ICON_REC .. "Recording… [a]")
eq("displaySlots hidden while recording", ms.displaySlots(), "")
vim.wait(200, function()
	return #refreshes > 0
end)
eq("lualine refreshed on start (while recording)", refreshes[1] and refreshes[1].recording, "a")
eq(
	"lualine refresh is forced, statusline only",
	refreshes[1] and refreshes[1].opts,
	{ place = { "statusline" }, force = true }
)
keys("A!<Esc>j")
refreshes = {}
keys("q")
eq("stopped", vim.fn.reg_recording(), "")
eq("F9 unmapped after recording", mapped("<F9>"), false)
vim.wait(200, function()
	return #refreshes > 0
end)
eq("lualine refreshed on stop, after reg_recording() is cleared", refreshes[1] and refreshes[1].recording, "")
eq("macro stored without toggle key", macro("a"), "A!<Esc>j")
eq("start not notified (lessNotifications)", #notes, 0)

-- Play once, then with a count.
keys("Q")
eq("played once", lines(), { "one!", "two!", "three", "four" })
keys("2Q")
eq("played with count", lines(), { "one!", "two!", "three!", "four!" })
eq("F9 unmapped after playback", mapped("<F9>"), false)

-- Switch slot; empty slot warns.
refreshes = {}
keys("<C-q>")
eq("switched to b", ms.displaySlots(), ICON_SLOTS .. "a[b]c")
eq("lualine refreshed immediately on switch", #refreshes, 1)
notes = {}
keys("Q")
eq("empty slot warning", notes[1] and notes[1].level, vim.log.levels.WARN)
keys("<C-q>")
keys("<C-q>")
eq("wrapped back to a", ms.displaySlots(), ICON_SLOTS .. "[a]bc")

-- Aborted (empty) recording keeps the previous macro.
keys("q")
keys("q")
eq("abort keeps previous", macro("a"), "A!<Esc>j")

-- A recording started and stopped without the toggle key also maps/unmaps the breakpoint key.
vim.cmd.normal({ "qz", bang = true })
eq("F9 mapped for a recording started elsewhere", mapped("<F9>"), true)
vim.cmd.normal({ "q", bang = true })
eq("F9 unmapped when that recording stops", mapped("<F9>"), false)

-- "## Heading" typed in insert mode is ordinary text, not a breakpoint.
reset({ "x" })
keys("q")
keys("o## Heading<Esc>")
keys("q")
eq("recorded markdown heading", macro("a"), "o##<Space>Heading<Esc>")
reset({ "x" })
notes = {}
keys("Q")
eq("markdown heading macro plays fully", lines(), { "x", "## Heading" })
eq("no breakpoint notification for ##", #notes, 0)
eq("break counter untouched", ms._state().break_counter, 0)

-- Breakpoints: record "A1<Esc><F9>A2<Esc>" and play in two steps.
reset({ "x" })
keys("q")
notes = {}
keys("A1<Esc><F9>A2<Esc>")
eq("breakpoint added while recording", last_note(), "Macro breakpoint added.")
keys("q")
eq("recorded breakpoint", macro("a"), "A1<Esc><F9>A2<Esc>")
reset({ "x" })
notes = {}
keys("Q")
eq("played to breakpoint", lines(), { "x1" })
eq("breakpoint notification", last_note(), "Reached Breakpoint #1")
eq("F9 unmapped between steps", mapped("<F9>"), false)
keys("Q")
eq("played rest", lines(), { "x12" })
eq("end notification", last_note(), "Reached end of macro")
eq("macro restored after partial play", macro("a"), "A1<Esc><F9>A2<Esc>")

-- A count plays the whole macro; the recorded F9 is a no-op because it is mapped during playback.
reset({ "x" })
keys("2Q")
eq("count ignores breakpoints", lines(), { "x1212" })
eq("F9 unmapped after count playback", mapped("<F9>"), false)

-- F9 outside a macro: not mapped, so nothing happens (no warning, no error).
notes = {}
keys("<F9>")
eq("F9 outside macros does nothing", #notes, 0)

-- Yank removes breakpoints; clipboard empty -> unnamed register.
vim.o.clipboard = ""
keys("yq")
eq("yank without breakpoints", vim.fn.getreg('"'), "A1<Esc>A2<Esc>")

-- Edit with special keys round-trips through keytrans (upstream fix #31).
local real_input = vim.ui.input
vim.ui.input = function(o, cb)
	eq("edit prompt", o.prompt, "Edit Macro [a]:")
	eq("edit default is readable", o.default, "A1<Esc><F9>A2<Esc>")
	cb("Ahey<Esc>")
end
keys("cq")
vim.ui.input = real_input
reset({ "z" })
keys("Q")
eq("edited macro plays", lines(), { "zhey" })

-- The mapping exists during playback (seen by <F2> inside the macro).
seen = {}
setmacro("a", "<F2>")
keys("Q")
eq("F9 mapped during playback", seen[1] and seen[1].f9, true)

-- Nested playback: an inner Q must not unmap the key while the outer macro still runs.
setmacro("b", "A1<Esc>")
setmacro("a", "<C-q>QA2<Esc><F9>A3<Esc>")
reset({ "x" })
keys("1Q")
eq("nested playback keeps F9 mapped for the outer macro", lines(), { "x123" })
eq("F9 unmapped after nested playback", mapped("<F9>"), false)
keys("<C-q><C-q>")
eq("back on slot a", ms.displaySlots(), ICON_SLOTS .. "[a]bc")

-- A failing macro still unmaps F9 and keeps the full macro in the register. (Called directly:
-- an error in a mapping is only reported as a message, not raised to nvim_feedkeys.)
setmacro("a", "/nomatchxyz<CR>")
reset({ "x" })
local ok, err = pcall(ms.play)
eq("failing macro raises", ok == false and tostring(err):find("E486") ~= nil, true)
eq("F9 unmapped after a failing macro", mapped("<F9>"), false)
setmacro("a", "A1<Esc><F9>/nomatchxyz<CR>")
reset({ "x" })
keys("Q")
ok = pcall(ms.play)
eq("failing breakpoint step raises", ok, false)
eq("full macro restored after a failing step", macro("a"), "A1<Esc><F9>/nomatchxyz<CR>")
eq("break counter reset after the last step", ms._state().break_counter, 0)
eq("F9 unmapped after a failing step", mapped("<F9>"), false)

-- Performance mode with lessNotifications: runs at once, adds to (not replaces) 'eventignore'
-- and restores every option exactly.
local PERF_EVENTS = "TextChangedI,TextChanged,InsertLeave,InsertEnter,InsertCharPre"
reset({ "" })
setmacro("a", "Ax<Esc><F2>")
vim.o.clipboard = "unnamedplus"
vim.o.lazyredraw = false
vim.o.eventignore = "BufEnter,FocusGained"
seen = {}
keys("100Q")
eq("perf playback ran 100 times without waiting", #lines()[1], 100)
eq(
	"eventignore during perf run keeps user value",
	seen[1] and seen[1].eventignore,
	"BufEnter,FocusGained," .. PERF_EVENTS
)
eq("lazyredraw set during perf run", seen[1] and seen[1].lazyredraw, true)
eq("clipboard cleared during perf run", seen[1] and seen[1].clipboard, "")
eq("F9 mapped during perf run", seen[1] and seen[1].f9, true)
eq("lazyredraw restored", vim.o.lazyredraw, false)
eq("clipboard restored", vim.o.clipboard, "unnamedplus")
eq("eventignore restored exactly", vim.o.eventignore, "BufEnter,FocusGained")
eq("F9 unmapped after perf run", mapped("<F9>"), false)

-- "all" with exclusions: the exclusion of an event that must be ignored is dropped for the run.
vim.o.eventignore = "all,-TextChanged,-BufEnter"
seen = {}
reset({ "" })
keys("100Q")
eq("eventignore with all: exclusion dropped", seen[1] and seen[1].eventignore, "all,-BufEnter")
eq("eventignore with all restored", vim.o.eventignore, "all,-TextChanged,-BufEnter")
vim.o.eventignore = ""

-- Performance mode error: options restored, error notified, F9 unmapped.
setmacro("a", "Ax<Esc>/nomatchxyz<CR>")
vim.o.eventignore = "BufEnter"
notes = {}
reset({ "" })
keys("100Q")
eq("perf error notified", notes[#notes] and notes[#notes].level, vim.log.levels.ERROR)
eq("perf error: eventignore restored", vim.o.eventignore, "BufEnter")
eq("perf error: lazyredraw restored", vim.o.lazyredraw, false)
eq("perf error: clipboard restored", vim.o.clipboard, "unnamedplus")
eq("perf error: F9 unmapped", mapped("<F9>"), false)
vim.o.eventignore = ""

-- With the notice shown, the run waits 500 ms and options change only when it starts.
ms.setup(vim.tbl_extend("force", OPTS, { lessNotifications = false }))
setmacro("a", "Ax<Esc>")
reset({ "" })
notes = {}
keys("100Q")
eq("notice shown", notes[1] and notes[1].msg:find("performance optimizations") ~= nil, true)
eq("not run yet", lines()[1], "")
eq(
	"options untouched while waiting",
	{ vim.o.lazyredraw, vim.o.clipboard, vim.o.eventignore },
	{ false, "unnamedplus", "" }
)
vim.wait(2000, function()
	return #lines()[1] == 100
end)
eq("deferred perf playback ran", #lines()[1], 100)
eq("deferred: options restored", { vim.o.lazyredraw, vim.o.clipboard, vim.o.eventignore }, { false, "unnamedplus", "" })
vim.o.clipboard = ""

-- A user-configured breakpoint key works the same way and an existing mapping on it is restored.
vim.keymap.set("n", "<F8>", "<Cmd>let g:f8 = 1<CR>")
ms.setup(vim.tbl_extend("force", OPTS, { mapping = { addBreakPoint = "<F8>" } }))
eq("custom key: own mapping kept when idle", vim.fn.maparg("<F8>", "n"), "<Cmd>let g:f8 = 1<CR>")
reset({ "x" })
keys("q")
eq("custom key mapped while recording", vim.fn.maparg("<F8>", "n"):find("^<Lua") ~= nil, true)
eq("F9 not mapped with a custom key", mapped("<F9>"), false)
keys("A1<Esc><F8>A2<Esc>")
keys("q")
eq("custom key: previous mapping restored", vim.fn.maparg("<F8>", "n"), "<Cmd>let g:f8 = 1<CR>")
reset({ "x" })
keys("Q")
eq("custom key splits playback", lines(), { "x1" })
keys("Q")
eq("custom key: rest played", lines(), { "x12" })
vim.keymap.del("n", "<F8>")

-- setup() again: back to the default key, nothing left mapped.
ms.setup(OPTS)
eq("re-setup: F8 not mapped", mapped("<F8>"), false)
eq("re-setup: F9 not mapped", mapped("<F9>"), false)
eq("re-setup: default key", ms._state().breakpoint_key, "<F9>")

-- Delete all.
keys("dq")
eq("all slots empty", { vim.fn.getreg("a"), vim.fn.getreg("b"), vim.fn.getreg("c") }, { "", "", "" })

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all macro-slots tests passed")

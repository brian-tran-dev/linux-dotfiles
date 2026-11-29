-- Run: nvim --clean --headless -l pack-local/macro-slots/tests/test_macro_slots.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)

local api = vim.api
local ms = require("macro_slots")

local notes = {}
vim.notify = function(msg, level)
	notes[#notes + 1] = { msg = msg, level = level }
end

ms.setup({ slots = { "a", "b", "c" }, lessNotifications = true, logLevel = vim.log.levels.INFO })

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

local ICON_SLOTS = "\243\176\131\189 "
local ICON_REC = "\239\128\189  "

eq("displaySlots initial", ms.displaySlots(), ICON_SLOTS .. "[a]bc")
eq("recordingStatus idle", ms.recordingStatus(), "")

-- Record "A!<Esc>j" into slot a.
reset({ "one", "two", "three", "four" })
keys("q")
eq("recording into a", vim.fn.reg_recording(), "a")
eq("recordingStatus while recording", ms.recordingStatus(), ICON_REC .. "Recording… [a]")
eq("displaySlots hidden while recording", ms.displaySlots(), "")
keys("A!<Esc>j")
keys("q")
eq("stopped", vim.fn.reg_recording(), "")
eq("macro stored without toggle key", vim.fn.keytrans(vim.fn.getreg("a")), "A!<Esc>j")
eq("start not notified (lessNotifications)", #notes, 0)

-- Play once, then with a count.
keys("Q")
eq("played once", lines(), { "one!", "two!", "three", "four" })
keys("2Q")
eq("played with count", lines(), { "one!", "two!", "three!", "four!" })

-- Switch slot; empty slot warns.
keys("<C-q>")
eq("switched to b", ms.displaySlots(), ICON_SLOTS .. "a[b]c")
notes = {}
keys("Q")
eq("empty slot warning", notes[1] and notes[1].level, vim.log.levels.WARN)
keys("<C-q>")
keys("<C-q>")
eq("wrapped back to a", ms.displaySlots(), ICON_SLOTS .. "[a]bc")

-- Aborted (empty) recording keeps the previous macro.
keys("q")
keys("q")
eq("abort keeps previous", vim.fn.keytrans(vim.fn.getreg("a")), "A!<Esc>j")

-- Breakpoints: record "A1<Esc>##A2<Esc>" and play in two steps.
reset({ "x" })
keys("q")
keys("A1<Esc>##A2<Esc>")
keys("q")
reset({ "x" })
notes = {}
keys("Q")
eq("played to breakpoint", lines(), { "x1" })
eq("breakpoint notification", notes[#notes] and notes[#notes].msg, "Reached Breakpoint #1")
keys("Q")
eq("played rest", lines(), { "x12" })
eq("end notification", notes[#notes] and notes[#notes].msg, "Reached end of macro")
eq("macro restored after partial play", vim.fn.keytrans(vim.fn.getreg("a")), "A1<Esc>##A2<Esc>")

-- Breakpoint outside recording warns.
notes = {}
keys("##")
eq("breakpoint outside recording", notes[1] and notes[1].level, vim.log.levels.WARN)

-- Yank removes breakpoints; clipboard empty -> unnamed register.
vim.o.clipboard = ""
keys("yq")
eq("yank without breakpoints", vim.fn.getreg('"'), "A1<Esc>A2<Esc>")

-- Edit with special keys round-trips through keytrans (upstream fix #31).
vim.ui.input = function(o, cb)
	eq("edit prompt", o.prompt, "Edit Macro [a]:")
	eq("edit default is readable", o.default, "A1<Esc>##A2<Esc>")
	cb("Ahey<Esc>")
end
keys("cq")
reset({ "z" })
keys("Q")
eq("edited macro plays", lines(), { "zhey" })

-- Performance path: count >= threshold restores options afterwards.
reset({ "" })
vim.fn.setreg("a", "Ax\27", "c")
vim.o.clipboard = "unnamedplus"
vim.o.lazyredraw = false
keys("100Q")
vim.wait(2000, function()
	return #lines()[1] == 100
end)
eq("perf playback ran 100 times", #lines()[1], 100)
eq("lazyredraw restored", vim.o.lazyredraw, false)
eq("clipboard restored", vim.o.clipboard, "unnamedplus")
eq("eventignore restored", vim.o.eventignore, "")

-- Delete all.
keys("dq")
eq("all slots empty", { vim.fn.getreg("a"), vim.fn.getreg("b"), vim.fn.getreg("c") }, { "", "", "" })

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all macro-slots tests passed")

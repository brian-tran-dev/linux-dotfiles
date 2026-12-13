-- Run with nvim --clean --headless -l this-file.lua.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local ENGLISH = "xkb:us::eng"

-- Fake IBus: one global engine, read with `ibus engine`, set with `ibus engine <name>`.
local engine, reachable, switches = "Bamboo", true, 0
local function finished(result)
	return { wait = function() return result end }
end
vim.system = function(command)
	assert(command[1] == "ibus" and command[2] == "engine", "unexpected command")
	if not reachable then return finished({ code = 1, stdout = "", stderr = "no daemon" }) end
	if command[3] then
		engine, switches = command[3], switches + 1
		return finished({ code = 0 })
	end
	return finished({ code = 0, stdout = engine .. "\n" })
end
vim.fn.executable = function() return 1 end

dofile(root .. "/lua/config/ibus.lua").setup()
local function fire(event) vim.api.nvim_exec_autocmds(event, {}) end

fire("InsertLeave")
assert(engine == ENGLISH, "leaving insert mode did not switch to English")
fire("InsertEnter")
assert(engine == "Bamboo", "entering insert mode did not restore Bamboo")

-- Typing English in insert mode keeps English the next time too.
engine = ENGLISH
fire("InsertLeave")
fire("InsertEnter")
assert(engine == ENGLISH, "English in insert mode was replaced")

-- An engine picked by hand in normal mode wins over the remembered one.
engine = "Bamboo"
fire("InsertLeave")
engine = "xkb:fr::fra"
fire("InsertEnter")
assert(engine == "xkb:fr::fra", "a hand-picked engine was overridden")

-- The desktop gets its engine back on focus loss and exit, English on focus gain.
engine = "Bamboo"
fire("InsertLeave")
fire("FocusLost")
assert(engine == "Bamboo", "focus loss did not give Bamboo back")
fire("FocusGained")
assert(engine == ENGLISH, "focus gain in normal mode did not switch to English")
fire("VimLeavePre")
assert(engine == "Bamboo", "exit did not give Bamboo back")

-- Terminal mode counts as typing.
fire("TermLeave")
assert(engine == ENGLISH, "leaving terminal mode did not switch to English")
fire("TermEnter")
assert(engine == "Bamboo", "entering terminal mode did not restore Bamboo")

-- No daemon: nothing is switched and nothing errors.
reachable = false
local before = switches
fire("InsertLeave")
fire("InsertEnter")
assert(switches == before, "switched engines without a reachable daemon")
reachable = true

-- Headless start (no UI attached) removes the autocmds.
fire("VimEnter")
engine = "Bamboo"
fire("InsertLeave")
assert(engine == "Bamboo", "headless session still switched engines")

print("IBus English outside insert mode: OK")
vim.cmd.qa({ bang = true })

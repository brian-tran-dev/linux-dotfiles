-- Keep IBus on English outside insert mode. A Vietnamese engine (Bamboo, Telex)
-- would otherwise eat normal-mode keys: `dd` becomes `đ`, `w` becomes `ư`.
-- The IBus engine is global to the desktop, so Neovim holds it on English only
-- while it has focus and is not typing; on focus loss or exit the engine that was
-- in use is given back. Tested by tests/ibus.lua.
local M = {}

local ENGLISH = "xkb:us::eng"
local TIMEOUT = 200 -- ms; `ibus engine` answers in under 10
local saved -- engine to give back when typing starts again
local pending -- an `ibus engine <name>` switch that may still be running

local function wait_pending()
	if pending then
		pcall(pending.wait, pending, TIMEOUT)
		pending = nil
	end
end

-- The active engine, or nil when IBus cannot be reached.
local function current()
	wait_pending()
	local ok, result = pcall(function()
		return vim.system({ "ibus", "engine" }, { text = true }):wait(TIMEOUT)
	end)
	if not ok or result.code ~= 0 then return nil end
	local name = vim.trim(result.stdout or "")
	return name ~= "" and name or nil
end

local function switch(engine)
	wait_pending()
	local ok, process = pcall(vim.system, { "ibus", "engine", engine })
	pending = ok and process or nil
end

-- Insert, replace and terminal modes take text; the others take commands.
local function typing()
	return vim.api.nvim_get_mode().mode:find("^[iRt]") ~= nil
end

-- Typing stops: remember the engine and switch to English.
local function hold()
	local engine = current()
	if not engine then return end
	saved = engine
	if engine ~= ENGLISH then switch(ENGLISH) end
end

-- Typing starts, or the desktop gets the engine back: restore the remembered
-- engine, unless it was changed by hand since Neovim set English.
local function release()
	if not saved or saved == ENGLISH then return end
	if current() == ENGLISH then switch(saved) end
end

function M.setup()
	if vim.fn.executable("ibus") ~= 1 then return end
	local group = vim.api.nvim_create_augroup("ibus_english_outside_insert", { clear = true })
	-- Callbacks must not return true: Neovim deletes an autocmd whose callback does.
	local function on(events, callback)
		vim.api.nvim_create_autocmd(events, { group = group, callback = function() callback() end })
	end
	on("VimEnter", function()
		-- Headless runs (tests, scripts) and sessions without a reachable IBus
		-- daemon leave the desktop's engine alone.
		if #vim.api.nvim_list_uis() == 0 or not current() then
			vim.api.nvim_del_augroup_by_id(group)
		elseif not typing() then
			hold()
		end
	end)
	on({ "InsertLeave", "TermLeave" }, hold)
	on({ "InsertEnter", "TermEnter" }, release)
	on("FocusGained", function()
		if not typing() then hold() end
	end)
	on("FocusLost", function()
		if not typing() then release() end
	end)
	on("VimLeavePre", function()
		if not typing() then release() end
		wait_pending()
	end)
end

return M

-- macro_slots: record/play macros through a small set of register "slots".
-- Reimplementation of chrisgrieser/nvim-recorder including the user's fork changes
-- (quieter notifications, compact slot display). nvim-dap integration is dropped.
-- Macros live in normal named registers (persisted by shada like any register).
local api = vim.api
local fn = vim.fn

local M = {}

M.defaults = {
	slots = { "a", "b" },
	-- "static": record into the active slot; "rotate": advance to the next slot before each recording.
	dynamicSlots = "static",
	mapping = {
		startStopRecording = "q",
		playMacro = "Q",
		switchSlot = "<C-q>",
		editMacro = "cq",
		deleteAllMacros = "dq",
		yankMacro = "yq",
		-- Mapped only while recording or playing (see set_breakpoint_map).
		addBreakPoint = "<F9>",
	},
	clear = false, -- clear all slots on setup
	logLevel = vim.log.levels.INFO,
	lessNotifications = false, -- only show essential notifications
	useNerdfontIcons = true,
	performanceOpts = {
		countThreshold = 100,
		lazyredraw = true,
		noSystemClipboard = true,
		autocmdEventsIgnore = { "TextChangedI", "TextChanged", "InsertLeave", "InsertEnter", "InsertCharPre" },
	},
}

-- Nerd font icons, byte-identical to nvim-recorder.
local ICON_MAP = "\239\128\189 " -- keymap descriptions
local ICON_RECORDING = "\239\128\189  " -- recordingStatus()
local ICON_SLOTS = "\243\176\131\189 " -- displaySlots()

local config
local slots = {}
local slot_index = 1
local break_counter = 0
local first_run = true
local breakpoint_key = "<F9>" -- keytrans() form of mapping.addBreakPoint
local recording_active = false -- between RecordingEnter and RecordingLeave
local play_depth = 0 -- playbacks started by this plugin that are still running
-- The breakpoint mapping while it exists; `saved` is a global mapping it replaced.
local bp_map = { active = false, key = nil, saved = nil }

--------------------------------------------------------------------------------
-- helpers

---@param mapping string
---@return string
local function normalize_keycodes(mapping)
	return fn.keytrans(api.nvim_replace_termcodes(mapping, true, true, true))
end

--- Register contents normalized so special keys always have one representation.
---@param reg string
---@return string
local function get_macro(reg)
	return api.nvim_replace_termcodes(fn.keytrans(fn.getreg(reg)), true, true, true)
end

---@param reg string
---@param keys string
local function set_macro(reg, keys)
	fn.setreg(reg, keys, "c")
end

---@param msg string
---@param importance "essential"|"nonessential"
---@param level? integer
local function notify(msg, importance, level)
	if importance == "nonessential" and config.lessNotifications then
		return
	end
	vim.notify(msg, level or config.logLevel, { title = "macro-slots" })
end

local function is_recording()
	return fn.reg_recording() ~= ""
end

local function is_playing()
	return fn.reg_executing() ~= ""
end

---@param keys string
local function normal(keys)
	vim.cmd.normal({ keys, bang = true })
end

local function current_reg()
	return slots[slot_index]
end

--- lualine keeps the last rendered status line until its next timer tick (1 s), so ask it to
--- redraw now. No-op without lualine; plain 'statusline' expressions are redrawn by Neovim.
local function refresh_statusline()
	local lualine = package.loaded["lualine"]
	if type(lualine) == "table" and type(lualine.refresh) == "function" then
		pcall(lualine.refresh, { place = { "statusline" }, force = true })
	end
end

--- The breakpoint key is mapped only while recording or playing: during a recording it marks a
--- breakpoint, during playback it must be a no-op (an unmapped key would beep and abort the macro).
--- Outside macros the key is left alone. A global mapping it replaced is restored afterwards.
---@param on boolean
local function set_breakpoint_map(on)
	if on == bp_map.active then
		return
	end
	if on then
		local existing = fn.maparg(breakpoint_key, "n", false, true)
		bp_map.saved = (existing.lhs and existing.buffer == 0) and existing or nil
		bp_map.key = breakpoint_key
		bp_map.active = true
		local icon = config.useNerdfontIcons and ICON_MAP or ""
		vim.keymap.set("n", breakpoint_key, M.add_breakpoint, { desc = icon .. "Insert Macro Breakpoint." })
	else
		bp_map.active = false
		pcall(vim.keymap.del, "n", bp_map.key)
		if bp_map.saved then
			pcall(fn.mapset, bp_map.saved)
		end
		bp_map.key, bp_map.saved = nil, nil
	end
end

local function sync_breakpoint_map()
	set_breakpoint_map(recording_active or play_depth > 0)
end

--- Run `:normal! {keys}` with the breakpoint key mapped, and unmap it afterwards even when the
--- macro errors or is interrupted. Errors are re-raised.
---@param keys string
local function execute(keys)
	play_depth = play_depth + 1
	local ok, err = pcall(function()
		sync_breakpoint_map()
		normal(keys)
	end)
	play_depth = play_depth - 1
	pcall(sync_breakpoint_map)
	if not ok then
		error(err, 0)
	end
end

--- 'eventignore' value that also ignores `events`, keeping the user's own entries.
---@param current string
---@param events string[]
---@return string
local function ignore_events(current, events)
	local wanted = {}
	for _, ev in ipairs(events) do
		wanted[ev:lower()] = true
	end
	local out, have = {}, {}
	for _, item in ipairs(vim.split(current, ",", { trimempty = true })) do
		local lower = item:lower()
		-- Drop "-Event" exclusions (used with "all") for the events that must be ignored.
		if not (lower:sub(1, 1) == "-" and wanted[lower:sub(2)]) then
			out[#out + 1] = item
			have[lower] = true
		end
	end
	if not have.all then
		for _, ev in ipairs(events) do
			if not have[ev:lower()] then
				out[#out + 1] = ev
				have[ev:lower()] = true
			end
		end
	end
	return table.concat(out, ",")
end

--- Play with the performance options set. They are set here, right before the run, and every
--- option is restored to its exact previous value afterwards, also when the macro errors.
---@param keys string
local function execute_with_performance_opts(keys)
	local perf = config.performanceOpts
	local saved = { eventignore = vim.o.eventignore }
	if perf.lazyredraw then
		saved.lazyredraw = vim.o.lazyredraw
	end
	if perf.noSystemClipboard then
		saved.clipboard = vim.o.clipboard
	end
	local ok, err = pcall(function()
		vim.o.eventignore = ignore_events(saved.eventignore, perf.autocmdEventsIgnore or {})
		if perf.lazyredraw then
			vim.o.lazyredraw = true
		end
		if perf.noSystemClipboard then
			vim.o.clipboard = ""
		end
		execute(keys)
	end)
	for name, value in pairs(saved) do
		pcall(api.nvim_set_option_value, name, value, {})
	end
	if not ok then
		notify(tostring(err), "essential", vim.log.levels.ERROR)
	end
end

--------------------------------------------------------------------------------
-- actions

function M.toggle_recording()
	if config.dynamicSlots == "rotate" and not first_run and not is_recording() then
		slot_index = slot_index % #slots + 1
	end
	first_run = false
	local reg = current_reg()

	if not is_recording() then
		break_counter = 0
		normal("q" .. reg)
		if not config.lessNotifications then
			notify("Recording to [" .. reg .. "]…", "essential")
		end
		return
	end

	local previous = get_macro(reg)
	normal("q")
	-- The key that stopped the recording was recorded too; strip it.
	local toggle = api.nvim_replace_termcodes(config.mapping.startStopRecording, true, true, true)
	local recording = get_macro(reg):sub(1, -(#toggle + 1))
	set_macro(reg, recording)

	if fn.keytrans(get_macro(reg)) == "" then
		if config.dynamicSlots == "rotate" then
			slot_index = slot_index == 1 and #slots or slot_index - 1
		end
		set_macro(reg, previous)
		notify("Recording aborted.", "essential")
	else
		notify("Recorded [" .. reg .. "]", "nonessential")
	end
end

function M.play()
	local reg = current_reg()
	local macro = get_macro(reg)

	if is_recording() then
		notify(
			"Playing the macro while it is recording would cause recursion problems. Aborting.\n"
				.. "(You can still use recursive macros by using `@"
				.. reg
				.. "`)",
			"essential",
			vim.log.levels.ERROR
		)
		normal("q")
		set_macro(reg, "")
		return
	end

	if macro == "" then
		notify("Macro Slot [" .. reg .. "] is empty.", "essential", vim.log.levels.WARN)
		return
	end

	local count_given = vim.v.count ~= 0
	local count = vim.v.count1
	-- keytrans() renders the breakpoint as e.g. "<F9>"; typed text can't produce that ("<" becomes "<lt>").
	local translated = fn.keytrans(macro)
	local has_breakpoints = translated:find(breakpoint_key, 1, true) ~= nil
	local perf = config.performanceOpts

	if has_breakpoints and not count_given then
		-- Play up to the next breakpoint.
		break_counter = break_counter + 1
		local step = break_counter
		local parts = vim.split(translated, breakpoint_key, { plain = true })
		local part = api.nvim_replace_termcodes(parts[step] or "", true, true, true)
		local ok, err = true, nil
		if part ~= "" then
			set_macro(reg, part)
			ok, err = pcall(execute, "@" .. reg)
			set_macro(reg, macro) -- always put the full macro back
		end
		local last = step >= #parts
		if last then
			break_counter = 0
		end
		if not ok then
			error(err, 0)
		end
		notify(last and "Reached end of macro" or ("Reached Breakpoint #" .. step), "essential")
	elseif count >= perf.countThreshold then
		local keys = count .. "@" .. reg
		if config.lessNotifications then
			-- The notice below is hidden, so there is nothing to wait for.
			execute_with_performance_opts(keys)
			return
		end
		local msg = "Running macro with performance optimizations…"
		if perf.lazyredraw then
			msg = msg .. "\nnvim might appear to freeze due to lazy redrawing. \nThis is to be expected and not a bug."
		end
		notify(msg, "nonessential")
		-- Deferred so the notification can be displayed before the blocking run.
		vim.defer_fn(function()
			execute_with_performance_opts(keys)
		end, 500)
	else
		execute(count .. "@" .. reg)
	end
end

function M.switch_slot()
	slot_index = slot_index % #slots + 1
	break_counter = 0
	local reg = current_reg()
	local content = fn.keytrans(get_macro(reg))
	local msg = " Now using macro slot [" .. reg .. "]"
	msg = msg .. (content ~= "" and (".\n" .. content) or "\n(empty)")
	notify(msg, "nonessential")
	refresh_statusline()
end

function M.edit()
	break_counter = 0
	local reg = current_reg()
	local prompt = #slots == 1 and "Edit Macro:" or ("Edit Macro [" .. reg .. "]:")
	vim.ui.input({ prompt = prompt, default = fn.keytrans(get_macro(reg)) }, function(edited)
		if not edited then
			return
		end
		set_macro(reg, api.nvim_replace_termcodes(edited, true, true, true))
		notify("Edited Macro [" .. reg .. "]:\n" .. edited, "nonessential")
	end)
end

---@param mode? "silent"
function M.delete_all(mode)
	break_counter = 0
	for _, reg in ipairs(slots) do
		set_macro(reg, "")
	end
	if mode ~= "silent" then
		notify("All macros deleted.", "nonessential")
	end
end

function M.yank()
	break_counter = 0
	local reg = current_reg()
	local content = fn.keytrans(get_macro(reg))
	if content == "" then
		notify("Nothing to copy, macro slot [" .. reg .. "] is still empty.", "essential", vim.log.levels.WARN)
		return
	end
	content = content:gsub(vim.pesc(breakpoint_key), "")
	local clipboard = vim.o.clipboard
	local target = clipboard:find("unnamed") and "+" or '"'
	fn.setreg(target, content)
	notify("Copied Macro [" .. reg .. "]:\n" .. content, "nonessential")
end

--- Bound to the breakpoint key while recording or playing (no-op during playback).
function M.add_breakpoint()
	if is_recording() then
		-- Nothing to do: the key itself is recorded and acts as the breakpoint marker.
		notify("Macro breakpoint added.", "essential")
	elseif not is_playing() then
		notify("Cannot insert breakpoint outside of a recording.", "essential", vim.log.levels.WARN)
	end
end

--------------------------------------------------------------------------------
-- status line components (same output as the nvim-recorder fork)

---@return string
function M.recordingStatus()
	if not is_recording() then
		return ""
	end
	local icon = config.useNerdfontIcons and ICON_RECORDING or ""
	return icon .. "Recording… [" .. current_reg() .. "]"
end

---@return string
function M.displaySlots()
	if is_recording() then
		return ""
	end
	local out = {}
	for _, reg in ipairs(slots) do
		if reg == current_reg() then
			out[#out + 1] = "[" .. reg .. "]"
		else
			out[#out + 1] = reg
		end
	end
	local output = table.concat(out)
	if output == "[ ]" then
		return ""
	end
	local icon = config.useNerdfontIcons and ICON_SLOTS or "RECs "
	return icon .. output
end

--------------------------------------------------------------------------------
-- setup

---@param opts? table
function M.setup(opts)
	set_breakpoint_map(false) -- drop a mapping left by an earlier setup() (it may use another key)
	config = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
	slot_index, break_counter, first_run = 1, 0, true

	slots = config.slots
	for _, reg in ipairs(slots) do
		if not reg:find("^%l$") then
			notify(('"%s" is an invalid slot. Choose only named registers (a-z).'):format(reg), "essential", vim.log.levels.ERROR)
			return
		end
	end

	if config.clear then
		M.delete_all("silent")
	end

	breakpoint_key = normalize_keycodes(config.mapping.addBreakPoint)
	local icon = config.useNerdfontIcons and ICON_MAP or ""
	local map = config.mapping
	local set = vim.keymap.set
	set("n", map.startStopRecording, M.toggle_recording, { desc = icon .. "Start/Stop Recording" })
	set("n", map.switchSlot, M.switch_slot, { desc = icon .. "Switch Macro Slot" })
	set("n", map.editMacro, M.edit, { desc = icon .. "Edit Macro" })
	set("n", map.yankMacro, M.yank, { desc = icon .. "Yank Macro" })
	set("n", map.deleteAllMacros, M.delete_all, { desc = icon .. "Delete All Macros" })
	set("n", map.playMacro, M.play, { desc = icon .. "Play Macro" })

	-- Recording state drives the breakpoint mapping and the status line refresh. The autocmds also
	-- cover recordings started or stopped without the toggle key.
	local group = api.nvim_create_augroup("macro_slots", { clear = true })
	api.nvim_create_autocmd("RecordingEnter", {
		group = group,
		callback = function()
			recording_active = true
			sync_breakpoint_map()
			vim.schedule(refresh_statusline)
		end,
	})
	api.nvim_create_autocmd("RecordingLeave", {
		group = group,
		callback = function()
			recording_active = false
			sync_breakpoint_map()
			-- reg_recording() is still set during RecordingLeave: refresh once it is cleared.
			vim.schedule(refresh_statusline)
		end,
	})
	recording_active, play_depth = is_recording(), 0
	sync_breakpoint_map()
end

-- Exposed for tests.
function M._state()
	return {
		slots = slots,
		slot_index = slot_index,
		break_counter = break_counter,
		breakpoint_key = breakpoint_key,
		breakpoint_mapped = bp_map.active,
	}
end

return M

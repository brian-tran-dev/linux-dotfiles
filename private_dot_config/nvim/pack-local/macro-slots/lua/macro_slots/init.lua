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
		addBreakPoint = "##",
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
local breakpoint_key = "##"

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
	local translated = fn.keytrans(macro)
	local has_breakpoints = translated:find(vim.pesc(breakpoint_key)) ~= nil
	local perf = config.performanceOpts

	if has_breakpoints and not count_given then
		-- Play up to the next breakpoint.
		break_counter = break_counter + 1
		local parts = {}
		for _, part in ipairs(vim.split(translated, breakpoint_key, { plain = true })) do
			parts[#parts + 1] = api.nvim_replace_termcodes(part, true, true, true)
		end
		set_macro(reg, parts[break_counter] or "")
		normal("@" .. reg)
		set_macro(reg, macro)
		if break_counter < #parts then
			notify("Reached Breakpoint #" .. break_counter, "essential")
		else
			notify("Reached end of macro", "essential")
			break_counter = 0
		end
	elseif count >= perf.countThreshold then
		local msg = "Running macro with performance optimizations…"
		if perf.lazyredraw then
			msg = msg .. "\nnvim might appear to freeze due to lazy redrawing. \nThis is to be expected and not a bug."
		end
		notify(msg, "nonessential")

		local original = { eventignore = vim.o.eventignore }
		if perf.lazyredraw then
			original.lazyredraw = vim.o.lazyredraw
			vim.o.lazyredraw = true
		end
		if perf.noSystemClipboard then
			original.clipboard = vim.o.clipboard
			vim.o.clipboard = ""
		end
		vim.opt.eventignore = perf.autocmdEventsIgnore

		-- Deferred so the notification can be displayed before the blocking run.
		vim.defer_fn(function()
			local ok, err = pcall(normal, count .. "@" .. reg)
			if perf.lazyredraw then
				vim.o.lazyredraw = original.lazyredraw
			end
			if perf.noSystemClipboard then
				vim.o.clipboard = original.clipboard
			end
			vim.o.eventignore = original.eventignore
			if not ok then
				notify(tostring(err), "essential", vim.log.levels.ERROR)
			end
		end, 500)
	else
		normal(count .. "@" .. reg)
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
	set("n", breakpoint_key, M.add_breakpoint, { desc = icon .. "Insert Macro Breakpoint." })
	set("n", map.playMacro, M.play, { desc = icon .. "Play Macro" })
end

-- Exposed for tests.
function M._state()
	return { slots = slots, slot_index = slot_index, break_counter = break_counter }
end

return M

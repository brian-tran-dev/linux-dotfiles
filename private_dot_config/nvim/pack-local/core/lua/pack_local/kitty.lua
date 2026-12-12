-- Kitty graphics transport shared by pack-local plugins (specs/kitty.md): capability
-- detection, graphics commands to the host terminal (wrapped for tmux passthrough
-- inside tmux), RGBA images as virtual placements, and the Unicode placeholder text
-- that shows them. Used by diff-view's image connectors and the scrollbar.
--
-- Nothing leaves the machine: commands go only to the attached terminal through
-- nvim_ui_send. Image temp files live in Neovim's own temp dir (removed when Neovim
-- exits); the terminal deletes each one when it reads it, and any it did not read
-- are removed after a few seconds, so files never pile up.
local api = vim.api
local uv = vim.uv or vim.loop

local M = {}

local function util_sanitize(s)
	return require("pack_local.util").sanitize(tostring(s or "")):sub(1, 120)
end

-- Row/column diacritics for U+10EEEE placeholders (kitty rowcolumn-diacritics.txt).
local DIACRITICS = {
	0x0305,0x030D,0x030E,0x0310,0x0312,0x033D,0x033E,0x033F,0x0346,0x034A,0x034B,0x034C,
	0x0350,0x0351,0x0352,0x0357,0x035B,0x0363,0x0364,0x0365,0x0366,0x0367,0x0368,0x0369,
	0x036A,0x036B,0x036C,0x036D,0x036E,0x036F,0x0483,0x0484,0x0485,0x0486,0x0487,0x0592,
	0x0593,0x0594,0x0595,0x0597,0x0598,0x0599,0x059C,0x059D,0x059E,0x059F,0x05A0,0x05A1,
	0x05A8,0x05A9,0x05AB,0x05AC,0x05AF,0x05C4,0x0610,0x0611,0x0612,0x0613,0x0614,0x0615,
	0x0616,0x0617,0x0657,0x0658,0x0659,0x065A,0x065B,0x065D,0x065E,0x06D6,0x06D7,0x06D8,
	0x06D9,0x06DA,0x06DB,0x06DC,0x06DF,0x06E0,0x06E1,0x06E2,0x06E4,0x06E7,0x06E8,0x06EB,
	0x06EC,0x0730,0x0732,0x0733,0x0735,0x0736,0x073A,0x073D,0x073F,0x0740,0x0741,0x0743,
	0x0745,0x0747,0x0749,0x074A,0x07EB,0x07EC,0x07ED,0x07EE,0x07EF,0x07F0,0x07F1,0x07F3,
	0x0816,0x0817,0x0818,0x0819,0x081B,0x081C,0x081D,0x081E,0x081F,0x0820,0x0821,0x0822,
	0x0823,0x0825,0x0826,0x0827,0x0829,0x082A,0x082B,0x082C,0x082D,0x0951,0x0953,0x0954,
	0x0F82,0x0F83,0x0F86,0x0F87,0x135D,0x135E,0x135F,0x17DD,0x193A,0x1A17,0x1A75,0x1A76,
	0x1A77,0x1A78,0x1A79,0x1A7A,0x1A7B,0x1A7C,0x1B6B,0x1B6D,0x1B6E,0x1B6F,0x1B70,0x1B71,
	0x1B72,0x1B73,0x1CD0,0x1CD1,0x1CD2,0x1CDA,0x1CDB,0x1CE0,0x1DC0,0x1DC1,0x1DC3,0x1DC4,
	0x1DC5,0x1DC6,0x1DC7,0x1DC8,0x1DC9,0x1DCB,0x1DCC,0x1DD1,0x1DD2,0x1DD3,0x1DD4,0x1DD5,
	0x1DD6,0x1DD7,0x1DD8,0x1DD9,0x1DDA,0x1DDB,0x1DDC,0x1DDD,0x1DDE,0x1DDF,0x1DE0,0x1DE1,
	0x1DE2,0x1DE3,0x1DE4,0x1DE5,0x1DE6,0x1DFE,0x20D0,0x20D1,0x20D4,0x20D5,0x20D6,0x20D7,
	0x20DB,0x20DC,0x20E1,0x20E7,0x20E9,0x20F0,0x2CEF,0x2CF0,0x2CF1,0x2DE0,0x2DE1,0x2DE2,
	0x2DE3,0x2DE4,0x2DE5,0x2DE6,0x2DE7,0x2DE8,0x2DE9,0x2DEA,0x2DEB,0x2DEC,0x2DED,0x2DEE,
	0x2DEF,0x2DF0,0x2DF1,0x2DF2,0x2DF3,0x2DF4,0x2DF5,0x2DF6,0x2DF7,0x2DF8,0x2DF9,0x2DFA,
	0x2DFB,0x2DFC,0x2DFD,0x2DFE,0x2DFF,0xA66F,0xA67C,0xA67D,0xA6F0,0xA6F1,0xA8E0,0xA8E1,
	0xA8E2,0xA8E3,0xA8E4,0xA8E5,0xA8E6,0xA8E7,0xA8E8,0xA8E9,0xA8EA,0xA8EB,0xA8EC,0xA8ED,
	0xA8EE,0xA8EF,0xA8F0,0xA8F1,0xAAB0,0xAAB2,0xAAB3,0xAAB7,0xAAB8,0xAABE,0xAABF,0xAAC1,
	0xFE20,0xFE21,0xFE22,0xFE23,0xFE24,0xFE25,0xFE26,0x10A0F,0x10A38,0x1D185,0x1D186,0x1D187,
	0x1D188,0x1D189,0x1D1AA,0x1D1AB,0x1D1AC,0x1D1AD,0x1D242,0x1D243,0x1D244
}
M.MAX_CELLS = #DIACRITICS

local function utf8(cp)
	if cp < 0x80 then
		return string.char(cp)
	elseif cp < 0x800 then
		return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
	elseif cp < 0x10000 then
		return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
	end
	return string.char(
		0xF0 + math.floor(cp / 0x40000),
		0x80 + math.floor(cp / 0x1000) % 0x40,
		0x80 + math.floor(cp / 0x40) % 0x40,
		0x80 + cp % 0x40
	)
end
M._utf8 = utf8

M.PLACEHOLDER = utf8(0x10EEEE)
local MARK = {}
for i, cp in ipairs(DIACRITICS) do
	MARK[i - 1] = utf8(cp)
end

--- Placeholder lines for a cols × rows virtual placement (row and column diacritics
--- on every cell). nil when larger than the diacritics table.
function M.placeholder_lines(cols, rows)
	if cols > M.MAX_CELLS or rows > M.MAX_CELLS then
		return nil
	end
	local lines = {}
	for r = 0, rows - 1 do
		local parts = {}
		for c = 0, cols - 1 do
			parts[c + 1] = M.PLACEHOLDER .. MARK[r] .. MARK[c]
		end
		lines[r + 1] = table.concat(parts)
	end
	return lines
end

--- Foreground colour that names image `id` in a placeholder cell (24-bit ids).
function M.id_color(id)
	return ("#%06x"):format(id % 0x1000000)
end

----------------------------------------------------------------------------------------
-- Image ids: random 24-bit base so other programs in the same terminal are unlikely
-- to collide; sequential after that.
----------------------------------------------------------------------------------------

local next_id
function M.alloc_id()
	if not next_id then
		math.randomseed(uv.hrtime() % 2147483647)
		next_id = math.random(0x100000, 0xD00000)
	end
	next_id = next_id + 1
	if next_id >= 0xFFFFF0 then
		next_id = 0x100001
	end
	return next_id
end

----------------------------------------------------------------------------------------
-- Wire
----------------------------------------------------------------------------------------

local st = {
	status = "unknown", -- unknown | probing | kitty | cells
	reason = nil,
	medium = "file", -- file (t=t temp file) | direct (base64 in the escape)
	tmux = false,
	cell = nil, -- { w, h } px
}
M._st = st

local sink -- tests: function(list_of_commands)

local function tmux_wrap(cmd)
	return "\27Ptmux;" .. cmd:gsub("\27", "\27\27") .. "\27\\"
end
M._tmux_wrap = tmux_wrap

--- Send graphics commands (a string or a list) to the host terminal.
function M.send(cmds)
	if type(cmds) == "string" then
		cmds = { cmds }
	end
	if st.tmux then
		local wrapped = {}
		for i, c in ipairs(cmds) do
			wrapped[i] = tmux_wrap(c)
		end
		cmds = wrapped
	end
	if sink then
		sink(cmds)
		return true
	end
	if not api.nvim_ui_send then
		return false
	end
	return pcall(api.nvim_ui_send, table.concat(cmds))
end

local function apc(keys, payload)
	return "\27_G" .. keys .. ";" .. (payload or "") .. "\27\\"
end

--- Parse a graphics reply. Returns { id, ok, message } or nil.
function M.parse_reply(seq)
	if type(seq) ~= "string" then
		return nil
	end
	local body = seq:match("_G([^\27]*)")
	if not body then
		return nil
	end
	local keys, msg = body:match("^([^;]*);(.*)$")
	if not keys then
		return nil
	end
	local id = tonumber(keys:match("i=(%d+)"))
	return { id = id, ok = msg == "OK", message = msg }
end

function M.is_da1(seq)
	return type(seq) == "string" and seq:match("^\27%[%?[%d;]*c$") ~= nil
end

----------------------------------------------------------------------------------------
-- Temp files (t=t): Neovim's temp dir; the name must contain "tty-graphics-protocol".
----------------------------------------------------------------------------------------

local pending = {} -- { path, t }
local file_seq = 0
local temp_dir

local function tmpdir()
	if temp_dir == nil then
		local ok, name = pcall(vim.fn.tempname)
		temp_dir = ok and vim.fn.fnamemodify(name, ":h") or false
	end
	return temp_dir or nil
end

local function prune(all)
	local now = uv.now()
	for i = #pending, 1, -1 do
		local p = pending[i]
		if all or now - p.t > 3000 or #pending > 16 then
			os.remove(p.path) -- usually already gone: the terminal deletes it on read
			table.remove(pending, i)
		end
	end
end
M._prune = prune
M._pending = function()
	return pending
end

local function write_temp(data, tag)
	local dir = tmpdir()
	if not dir then
		return nil
	end
	file_seq = file_seq + 1
	local path = ("%s/tty-graphics-protocol-packlocal-%s-%d.rgba"):format(dir, tag or "img", file_seq)
	local fh = io.open(path, "wb")
	if not fh then
		return nil
	end
	local ok = fh:write(data)
	fh:close()
	if not ok then
		os.remove(path)
		return nil
	end
	prune(false)
	pending[#pending + 1] = { path = path, t = uv.now() }
	return path
end

----------------------------------------------------------------------------------------
-- Images
----------------------------------------------------------------------------------------

local owned = {} -- id -> true (errors for these ids downgrade the renderer)
local CHUNK = 4096

--- Commands that transmit `rgba` (w*h*4 bytes) as image `id` with a cols × rows
--- virtual placement for Unicode placeholders.
function M.transmit_commands(id, rgba, w, h, cols, rows, medium)
	local keys = ("a=T,U=1,i=%d,f=32,s=%d,v=%d,c=%d,r=%d,q=1"):format(id, w, h, cols, rows)
	if (medium or st.medium) == "file" then
		local path = write_temp(rgba)
		if path then
			return { apc(keys .. ",t=t", vim.base64.encode(path)) }
		end
	end
	local data = vim.base64.encode(rgba)
	local cmds, n = {}, #data
	for i = 1, math.max(n, 1), CHUNK do
		local more = i + CHUNK <= n and 1 or 0
		local chunk = data:sub(i, i + CHUNK - 1)
		if i == 1 then
			cmds[#cmds + 1] = apc(keys .. ",t=d,m=" .. more, chunk)
		else
			cmds[#cmds + 1] = apc("m=" .. more, chunk)
		end
	end
	return cmds
end

function M.transmit(id, rgba, w, h, cols, rows)
	owned[id] = true
	return M.send(M.transmit_commands(id, rgba, w, h, cols, rows))
end

--- Delete images and free their data (their virtual placements go with them).
function M.delete(ids)
	local cmds = {}
	for _, id in ipairs(ids) do
		if owned[id] then
			owned[id] = nil
			cmds[#cmds + 1] = apc(("a=d,d=I,i=%d,q=2"):format(id))
		end
	end
	if #cmds > 0 then
		M.send(cmds)
	end
end

----------------------------------------------------------------------------------------
-- Cell size in pixels (images are drawn at native resolution)
----------------------------------------------------------------------------------------

local measure_override

local function measure()
	if measure_override then
		return measure_override()
	end
	local ok_ffi, ffi = pcall(require, "ffi")
	if not ok_ffi then
		return nil
	end
	pcall(ffi.cdef, "struct pack_local_winsize { unsigned short ws_row, ws_col, ws_xpixel, ws_ypixel; };")
	pcall(ffi.cdef, "int ioctl(int fd, unsigned long request, ...);")
	pcall(ffi.cdef, "int isatty(int fd);")
	local request = ffi.os == "OSX" and 0x40087468 or 0x5413 -- TIOCGWINSZ
	local ok, size = pcall(function()
		-- the Neovim server inherits the terminal on its standard fds from the TUI
		for fd = 0, 2 do
			if ffi.C.isatty(fd) == 1 then
				local ws = ffi.new("struct pack_local_winsize")
				if ffi.C.ioctl(fd, request, ws) == 0 and ws.ws_col > 0 and ws.ws_row > 0 and ws.ws_xpixel > 0 and ws.ws_ypixel > 0 then
					return { w = math.floor(ws.ws_xpixel / ws.ws_col), h = math.floor(ws.ws_ypixel / ws.ws_row) }
				end
			end
		end
	end)
	return ok and size or nil
end

--- { w, h } of one cell in pixels: `px` (a caller's option, { w, h }) when given, else
--- the terminal's reported size, else an estimate (terminals fit the image keeping its
--- aspect).
---@param px? integer[]
function M.cell_size(px)
	if type(px) == "table" and tonumber(px[1]) and tonumber(px[2]) then
		return { w = math.floor(px[1]), h = math.floor(px[2]) }
	end
	if not st.cell or st.cell.estimated then
		st.cell = measure() or { w = 10, h = 20, estimated = true }
	end
	return st.cell
end

--- Re-read the cell size (font or terminal resize). True when it changed.
function M.remeasure()
	local before = st.cell
	st.cell = nil
	local after = M.cell_size()
	return not before or before.w ~= after.w or before.h ~= after.h
end

----------------------------------------------------------------------------------------
-- Detection
----------------------------------------------------------------------------------------

local listeners = {} -- key -> fn(status)
local QUERY_ID = 0x0D1F01
local probe_group, watch_group

local function notify_all()
	vim.schedule(function()
		for _, fn in pairs(vim.tbl_extend("force", {}, listeners)) do
			pcall(fn, st.status)
		end
	end)
end

-- A font size change alters the cell size in pixels. Usually the rows and columns
-- change too and VimResized re-reads it (callers do). When they do not, nothing tells
-- Neovim: its server runs detached from the terminal, so it gets no SIGWINCH. So while
-- something listens (on_change) and Neovim has focus, re-read the size once a second
-- (one ioctl, no redraw unless it changed). Only when images are in use; stops on
-- FocusLost and when the last listener leaves.
local poll_ms = 1000
local poll_timer
local focused = true

local function poll_stop()
	if poll_timer and not poll_timer:is_closing() then
		poll_timer:stop()
		poll_timer:close()
	end
	poll_timer = nil
end

local function poll_start()
	if poll_timer or not focused or st.status ~= "kitty" or not next(listeners) then
		return
	end
	poll_timer = uv.new_timer()
	poll_timer:start(poll_ms, poll_ms, vim.schedule_wrap(function()
		if st.status == "kitty" and M.remeasure() then
			notify_all()
		end
	end))
end

local function set_status(status, reason)
	local changed = st.status ~= status
	st.status, st.reason = status, reason
	if status == "kitty" then
		poll_start()
	else
		poll_stop()
	end
	if changed and (status == "kitty" or status == "cells") then
		notify_all()
	end
end

--- Precondition failures that need no probe; nil when probing makes sense.
local function blocker()
	if not pcall(require, "ffi") then
		return "LuaJIT ffi unavailable"
	end
	if not api.nvim_ui_send then
		return "nvim_ui_send unavailable"
	end
	local tty = false
	for _, ui in ipairs(api.nvim_list_uis()) do
		if ui.stdout_tty then
			tty = true
		end
	end
	if not tty then
		return "no terminal UI (GUI or headless)"
	end
	if not vim.o.termguicolors then
		return "termguicolors is off"
	end
end

local function install_watch()
	if watch_group then
		return
	end
	watch_group = api.nvim_create_augroup("pack_local_kitty", { clear = true })
	-- an error for one of our images: retry without temp files, then give up on images
	api.nvim_create_autocmd("TermResponse", {
		group = watch_group,
		callback = function(ev)
			local r = M.parse_reply((ev.data or {}).sequence or vim.v.termresponse)
			if r and r.id and owned[r.id] and not r.ok and st.status == "kitty" then
				if st.medium == "file" then
					st.medium = "direct"
					notify_all()
				else
					set_status("cells", "terminal rejected an image: " .. util_sanitize(r.message))
				end
			end
		end,
	})
	-- a terminal attaching, or termguicolors turned on: decide again
	local function again()
		if st.status ~= "probing" then
			st.status, st.reason = "unknown", nil
			st.cell = nil
			if next(listeners) then
				vim.schedule(function()
					M.resolve(st.want)
				end)
			end
		end
	end
	api.nvim_create_autocmd("FocusLost", {
		group = watch_group,
		callback = function()
			focused = false
			poll_stop()
		end,
	})
	api.nvim_create_autocmd("FocusGained", {
		group = watch_group,
		callback = function()
			focused = true
			poll_start()
		end,
	})
	api.nvim_create_autocmd("UIEnter", { group = watch_group, callback = again })
	api.nvim_create_autocmd("OptionSet", { group = watch_group, pattern = "termguicolors", callback = again })
	api.nvim_create_autocmd("VimLeavePre", {
		group = watch_group,
		callback = function()
			prune(true)
		end,
	})
end

--- Ask tmux (it answers DA1 itself and swallows the outer terminal's replies).
local function resolve_tmux(done)
	local pane = vim.env.TMUX_PANE
	local function q(args)
		local argv = { "tmux" }
		vim.list_extend(argv, args)
		local ok, res = pcall(function()
			return vim.system(argv, { text = true, timeout = 2000 }):wait(2500)
		end)
		if ok and res and res.code == 0 then
			return vim.trim(res.stdout or "")
		end
	end
	vim.schedule(function()
		local target = pane and { "-t", pane } or {}
		local term = q(vim.list_extend({ "display-message", "-p" }, vim.list_extend(vim.deepcopy(target), { "#{client_termname}" })))
		local pass = q(vim.list_extend({ "show-options", "-pqv" }, vim.list_extend(vim.deepcopy(target), { "allow-passthrough" })))
		if not pass or pass == "" then
			pass = q({ "show-options", "-gwqv", "allow-passthrough" })
		end
		if not term then
			return done(false, "tmux did not answer")
		end
		if pass ~= "on" and pass ~= "all" then
			return done(false, "tmux allow-passthrough is off")
		end
		if not (term:find("kitty", 1, true) or term:find("ghostty", 1, true)) then
			return done(false, "tmux client terminal is " .. util_sanitize(term))
		end
		done(true)
	end)
end

--- Probe in band: a graphics query (direct and temp file) followed by DA1. A
--- graphics OK before the DA1 reply means images work; DA1 first means not.
local function probe(done)
	local got, finished = {}, false
	local file = write_temp("\0\0\0", "probe")
	local timer = uv.new_timer()
	local function finish(ok, reason)
		if finished then
			return
		end
		finished = true
		pcall(api.nvim_del_augroup_by_id, probe_group)
		if timer and not timer:is_closing() then
			timer:stop()
			timer:close()
		end
		st.medium = got.file and "file" or "direct"
		done(ok, reason)
	end
	probe_group = api.nvim_create_augroup("pack_local_kitty_probe", { clear = true })
	api.nvim_create_autocmd("TermResponse", {
		group = probe_group,
		callback = function(ev)
			local seq = (ev.data or {}).sequence or vim.v.termresponse
			local r = M.parse_reply(seq)
			if r then
				if r.id == QUERY_ID then
					got.direct, got.error = r.ok, (not r.ok) and r.message or nil
				elseif r.id == QUERY_ID + 1 and r.ok then
					got.file = true
				end
				return
			end
			if M.is_da1(seq) then
				if got.direct then
					return vim.schedule(function()
						finish(true)
					end)
				end
				-- may be a late answer to one of Neovim's own queries: short grace
				vim.defer_fn(function()
					finish(got.direct == true, (not got.direct) and (got.error and ("terminal rejected the query: " .. util_sanitize(got.error)) or "no graphics reply before DA1") or nil)
				end, 80)
			end
		end,
	})
	-- a blocked event loop delays replies; only give up after a long wait
	timer:start(5000, 0, vim.schedule_wrap(function()
		finish(got.direct == true, (not got.direct) and "no reply from the terminal" or nil)
	end))
	local cmds = { apc(("i=%d,s=1,v=1,a=q,t=d,f=24,U=1"):format(QUERY_ID), "AAAA") }
	if file then
		cmds[#cmds + 1] = apc(("i=%d,s=1,v=1,a=q,t=t,f=24,U=1"):format(QUERY_ID + 1), vim.base64.encode(file))
	end
	local da1 = "\27[c"
	if sink then
		sink(vim.list_extend(cmds, { da1 }))
	elseif not pcall(api.nvim_ui_send, table.concat(cmds) .. da1) then
		finish(false, "nvim_ui_send failed")
	end
end

--- Renderer for a caller: "kitty" or "cells" ("unknown"/"probing" draw cells). `mode`
--- is the caller's option: "cells" answers "cells" without touching the shared state
--- (another plugin may still use images), "kitty" skips the probe (trusting the
--- option), "auto" (default) detects once per Neovim.
---@param mode? "auto"|"kitty"|"cells"
function M.resolve(mode)
	mode = mode or "auto"
	if mode == "cells" then
		return "cells"
	end
	st.want = mode
	install_watch()
	if st.status == "kitty" or st.status == "cells" or st.status == "probing" then
		return st.status
	end
	local why = blocker()
	if why then
		set_status("cells", why)
		return st.status
	end
	st.tmux = (vim.env.TMUX or "") ~= ""
	if mode == "kitty" then
		set_status("kitty", "forced by option")
		return st.status
	end
	st.status = "probing"
	local function done(ok, reason)
		set_status(ok and "kitty" or "cells", reason)
	end
	if st.tmux then
		st.medium = "file"
		resolve_tmux(done)
	else
		probe(done)
	end
	return st.status
end

function M.status()
	return st.status, st.reason, st.medium
end

--- Call fn(status) whenever the renderer flips. Returns an unsubscribe function.
function M.on_change(key, fn)
	listeners[key] = fn
	poll_start()
	return function()
		listeners[key] = nil
		if not next(listeners) then
			poll_stop()
		end
	end
end

--- One line for an info view: `label` names what is drawn ("connectors", ...).
---@param label? string
function M.describe(label)
	label = label or "images"
	local s = st.status
	if s == "kitty" then
		local c = st.cell
		return ("%s: kitty images (%s%s%s)"):format(
			label,
			st.medium == "file" and "temp files" or "inline",
			st.tmux and ", tmux passthrough" or "",
			c and (", cell %dx%d px%s"):format(c.w, c.h, c.estimated and " estimated" or "") or ""
		)
	end
	if s == "cells" then
		return label .. ": block characters" .. (st.reason and (" (" .. st.reason .. ")") or "")
	end
	return label .. ": " .. s
end

-- test hooks
function M._set_sink(fn)
	sink = fn
end
function M._set_measure(fn)
	measure_override = fn
	st.cell = nil
end
function M._polling()
	return poll_timer ~= nil
end
function M._set_poll_ms(ms)
	poll_ms = ms
	poll_stop()
	poll_start()
end
function M._reset(status, medium)
	st.status, st.reason, st.medium, st.tmux, st.cell, st.want = status or "unknown", nil, medium or "file", false, nil, nil
end
M._QUERY_ID = QUERY_ID

return M

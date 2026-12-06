-- Buffer-local session keys with save/restore of shadowed mappings and, on real
-- file buffers, a window check that falls through to the key's normal behaviour
-- outside session windows (specs/commands-keymaps.md "Keys on real file buffers").
local api = vim.api

local M = {}

---@type { buf: integer, mode: string, lhs: string, saved: table|nil }[]
local installed = {}

local function termcodes(s)
	return api.nvim_replace_termcodes(s, true, true, true)
end

--- Run a mapping dict from maparg()/nvim_get_keymap().
local function run_map(m, count_prefix)
	if m.callback then
		if m.expr == 1 then
			local keys = m.callback()
			if type(keys) == "string" and keys ~= "" then
				if m.replace_keycodes == 1 then
					keys = termcodes(keys)
				end
				api.nvim_feedkeys(keys, m.noremap == 1 and "n" or "m", false)
			end
		else
			m.callback()
		end
		return
	end
	local rhs = m.rhs or ""
	if m.expr == 1 then
		local ok, keys = pcall(api.nvim_eval, rhs)
		rhs = ok and keys or ""
	end
	api.nvim_feedkeys(count_prefix .. termcodes(rhs), m.noremap == 1 and "n" or "m", false)
end

--- What `lhs` would do without our buffer-local mapping.
local function fallthrough(mode, lhs, saved)
	local count = vim.v.count > 0 and tostring(vim.v.count) or ""
	if saved then
		return run_map(saved, count)
	end
	local want = termcodes(lhs)
	for _, m in ipairs(api.nvim_get_keymap(mode)) do
		if termcodes(m.lhs) == want then
			return run_map(m, count)
		end
	end
	api.nvim_feedkeys(count .. want, "n", false)
end

--- Map `lhs` on `buf`. `fn` gets no args. opts.check: fun(): boolean — when it
--- returns false the key falls through (used on real file buffers).
---@param buf integer
---@param modes string|string[]
---@param lhs string
---@param fn function
---@param opts? { desc?: string, check?: fun(): boolean, nowait?: boolean }
function M.map(buf, modes, lhs, fn, opts)
	opts = opts or {}
	if type(modes) == "string" then
		modes = { modes }
	end
	for _, mode in ipairs(modes) do
		-- already ours? replace without saving our own mapping as "shadowed"
		local existing
		for i, it in ipairs(installed) do
			if it.buf == buf and it.mode == mode and it.lhs == lhs then
				existing = i
				break
			end
		end
		local saved
		if existing then
			saved = installed[existing].saved
			table.remove(installed, existing)
		else
			local ok, d = pcall(api.nvim_buf_call, buf, function()
				return vim.fn.maparg(lhs, mode, false, true)
			end)
			if ok and type(d) == "table" and d.buffer == 1 and d.lhs then
				saved = d
			end
		end
		local check = opts.check
		vim.keymap.set(mode, lhs, function()
			if check and not check() then
				return fallthrough(mode, lhs, saved)
			end
			fn()
		end, { buffer = buf, desc = opts.desc, nowait = opts.nowait, silent = true })
		installed[#installed + 1] = { buf = buf, mode = mode, lhs = lhs, saved = saved }
	end
end

local function remove(it)
	if not api.nvim_buf_is_valid(it.buf) then
		return
	end
	pcall(vim.keymap.del, it.mode, it.lhs, { buffer = it.buf })
	if it.saved then
		pcall(api.nvim_buf_call, it.buf, function()
			vim.fn.mapset(it.mode, false, it.saved)
		end)
	end
end

--- Remove our mappings from one buffer (restoring what they shadowed).
function M.unmap_buf(buf)
	for i = #installed, 1, -1 do
		local it = installed[i]
		if it.buf == buf then
			remove(it)
			table.remove(installed, i)
		end
	end
end

--- Remove every session mapping from every buffer.
function M.unmap_all()
	for i = #installed, 1, -1 do
		remove(installed[i])
	end
	installed = {}
end

--- Buffers that currently carry session mappings.
function M.buffers()
	local seen, out = {}, {}
	for _, it in ipairs(installed) do
		if not seen[it.buf] then
			seen[it.buf] = true
			out[#out + 1] = it.buf
		end
	end
	return out
end

function M.has(buf, mode, lhs)
	for _, it in ipairs(installed) do
		if it.buf == buf and it.mode == mode and it.lhs == lhs then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------------------
-- Command-line abbreviations (lowercase names for capitalized commands)
----------------------------------------------------------------------------------------

local abbrevs = {} ---@type table<string, string> name -> target

-- Abbreviations only expand on typed (or remapped) keys. A plugin that maps <CR>
-- on the command line and feeds it back non-remapped (blink.cmp does) skips the
-- expansion, so the command line is also rewritten just before it runs.
local cmdline_group
local function ensure_cmdline_hook()
	if cmdline_group then
		return
	end
	cmdline_group = api.nvim_create_augroup("diff_view_cmdline", { clear = true })
	api.nvim_create_autocmd("CmdlineLeave", {
		group = cmdline_group,
		callback = function()
			if vim.fn.getcmdtype() ~= ":" or (vim.v.event and vim.v.event.abort) then
				return
			end
			local line = vim.fn.getcmdline()
			local name, rest = line:match("^%s*([%a]+)(.*)$")
			local target = name and abbrevs[name]
			if target and (rest == "" or rest:match("^%s")) then
				vim.fn.setcmdline(target .. rest)
			end
		end,
	})
end

--- `:name` typed as the whole command expands to `:Target`.
function M.abbrev(name, target)
	vim.keymap.set("ca", name, function()
		if vim.fn.getcmdtype() == ":" and vim.fn.getcmdline() == name then
			return target
		end
		return name
	end, { expr = true, desc = "diff-view: " .. target })
	abbrevs[name] = target
	ensure_cmdline_hook()
end

function M.unabbrev(name)
	if abbrevs[name] then
		pcall(vim.keymap.del, "ca", name)
		abbrevs[name] = nil
	end
end

return M

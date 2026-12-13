-- Small shared helpers for diff-view.
local core = require("pack_local.util")
local api = vim.api

local M = {}

M.sanitize = core.sanitize
M.debounce = core.debounce

--- Notify with the plugin title.
---@param msg string
---@param level? integer
function M.notify(msg, level)
	vim.notify(msg, level or vim.log.levels.INFO, { title = "diff-view" })
end

--- Split text into lines. A trailing newline does not add an empty last line;
--- "" gives {}.
---@param text string
---@return string[]
function M.split_lines(text)
	if text == "" then
		return {}
	end
	local lines = vim.split(text, "\n", { plain = true })
	if lines[#lines] == "" then
		lines[#lines] = nil
	end
	return lines
end

--- Show `buf` in `win` even when the window has 'winfixbuf'.
---@param win integer
---@param buf integer
function M.set_win_buf(win, buf)
	if not api.nvim_win_is_valid(win) or not api.nvim_buf_is_valid(buf) then
		return
	end
	if api.nvim_win_get_buf(win) == buf then
		return
	end
	local fixed = vim.wo[win].winfixbuf
	if fixed then
		vim.wo[win].winfixbuf = false
	end
	api.nvim_win_set_buf(win, buf)
	if fixed then
		vim.wo[win].winfixbuf = true
	end
end

--- Whether files of filetype `ft` soft-wrap in diff panes (option `wrap_filetypes`).
---@param ft? string
---@param opts? table
---@return boolean
function M.soft_wrap_ft(ft, opts)
	if not ft or ft == "" then
		return false
	end
	opts = opts or require("diff_view.config").options
	for _, f in ipairs(opts.wrap_filetypes or {}) do
		if f == ft then
			return true
		end
	end
	return false
end

--- Window options soft wrap sets (saved by the views before, restored after).
M.SOFT_WRAP_WO = { "wrap", "linebreak", "breakindent", "list" }

--- Soft wrap on a diff pane, as vim-pencil's soft mode sets it (wrap at word
--- boundaries, wrapped rows indented like their line, no 'list' markers). Marks the
--- window so `layout:pane_options` keeps it (it sets nowrap in the multi view).
---@param win integer
function M.set_soft_wrap(win)
	if not api.nvim_win_is_valid(win) then
		return
	end
	vim.w[win].diff_view_soft_wrap = true
	local wo = vim.wo[win]
	wo.wrap = true
	wo.linebreak = true
	wo.breakindent = true
	wo.list = false
end

--- Forget the soft-wrap mark of a pane (its view closed).
---@param win integer
function M.clear_soft_wrap(win)
	if api.nvim_win_is_valid(win) then
		vim.w[win].diff_view_soft_wrap = nil
	end
end

--- New read-only scratch buffer (no file, no swap, no undo, wiped when hidden).
---@param name? string  unique-ified buffer name shown in the winbar/statusline
---@param ft? string    filetype (treesitter highlighting); nil for none
---@return integer buf
function M.scratch(name, ft)
	local buf = api.nvim_create_buf(false, true)
	local bo = vim.bo[buf]
	bo.buftype = "nofile"
	bo.bufhidden = "wipe"
	bo.swapfile = false
	bo.undolevels = -1
	bo.modifiable = false
	bo.readonly = true
	if name then
		pcall(api.nvim_buf_set_name, buf, ("diffview://%d/%s"):format(buf, name))
	end
	if ft and ft ~= "" then
		bo.filetype = ft
	end
	return buf
end

--- Replace all lines of a (possibly non-modifiable) scratch buffer.
---@param buf integer
---@param lines string[]
---@param first? integer 0-based first line (default 0)
---@param last? integer 0-based end (default -1)
function M.set_lines(buf, lines, first, last)
	local bo = vim.bo[buf]
	local mod, ro = bo.modifiable, bo.readonly
	bo.modifiable = true
	bo.readonly = false
	api.nvim_buf_set_lines(buf, first or 0, last or -1, false, lines)
	bo.modifiable = mod
	bo.readonly = ro
	bo.modified = false
end

--- Filetype for a path (and optional content), without side effects.
---@param path string
---@param lines? string[]
---@return string|nil
function M.filetype(path, lines)
	local ok, ft = pcall(vim.filetype.match, { filename = path, contents = lines })
	return ok and ft or nil
end

--- Display width of a string.
function M.width(s)
	return api.nvim_strwidth(s)
end

--- Shorten `s` in the middle with "…" to at most `max` display cells.
function M.shorten_middle(s, max)
	if api.nvim_strwidth(s) <= max then
		return s
	end
	if max <= 1 then
		return "…"
	end
	local chars = vim.fn.split(s, "\\zs")
	local left, right = {}, {}
	local lw, rw, budget = 0, 0, max - 1
	local i, j = 1, #chars
	while i <= j do
		local take_left = lw <= rw
		local c = take_left and chars[i] or chars[j]
		local w = api.nvim_strwidth(c)
		if lw + rw + w > budget then
			break
		end
		if take_left then
			left[#left + 1] = c
			lw = lw + w
			i = i + 1
		else
			table.insert(right, 1, c)
			rw = rw + w
			j = j - 1
		end
	end
	return table.concat(left) .. "…" .. table.concat(right)
end

--- Relative time wording used by :diffLog and :dinfo.
---@param t integer unix time
---@param now? integer
function M.relative_time(t, now)
	local d = (now or os.time()) - t
	if d < 60 then
		return "just now"
	end
	local function unit(n, word)
		n = math.floor(n)
		return ("%d %s%s ago"):format(n, word, n == 1 and "" or "s")
	end
	if d < 3600 then
		return unit(d / 60, "minute")
	elseif d < 86400 then
		return unit(d / 3600, "hour")
	elseif d < 86400 * 30 then
		return unit(d / 86400, "day")
	elseif d < 86400 * 365 then
		return unit(d / (86400 * 30), "month")
	end
	return unit(d / (86400 * 365), "year")
end

--- "2 hours ago (2026-12-06 09:14)"
function M.date_line(t, now)
	return ("%s (%s)"):format(M.relative_time(t, now), os.date("%Y-%m-%d %H:%M", t))
end

return M

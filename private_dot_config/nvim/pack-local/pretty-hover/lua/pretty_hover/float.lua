-- The hover floating window: opens next to the cursor and takes focus.
local api = vim.api
local M = {}

local hl_ns = api.nvim_create_namespace("pretty_hover_hl")
local augroup = api.nvim_create_augroup("pretty_hover_float", { clear = true })

---@type integer|nil
M.win = nil
---@type integer|nil
M.buf = nil

function M.is_open()
	return M.win ~= nil and api.nvim_win_is_valid(M.win)
end

function M.close()
	if M.is_open() then
		api.nvim_win_close(M.win, true)
	end
	M.win, M.buf = nil, nil
end

---@param lines string[]
---@param cfg table
---@return integer width, integer height
local function size(lines, cfg)
	local border_w = (cfg.border and cfg.border ~= "none" and cfg.border ~= "") and 2 or 0
	local width = 1
	local widths = {}
	for i, line in ipairs(lines) do
		widths[i] = vim.fn.strdisplaywidth(line)
		width = math.max(width, widths[i])
	end
	local screen_w = api.nvim_win_get_width(0)
	width = math.max(1, math.min(width, screen_w - border_w, cfg.max_width or math.huge))

	local height = 0
	for i = 1, #lines do
		if cfg.wrap then
			height = height + math.max(1, math.ceil(widths[i] / width))
		else
			height = height + 1
		end
	end
	height = math.max(1, height)
	if cfg.max_height then
		height = math.min(height, cfg.max_height)
	end
	return width, height
end

--- Highlight using treesitter without setting 'filetype' (avoids running ftplugins).
---@param buf integer
---@param ft string
local function start_highlight(buf, ft)
	local lang = vim.treesitter.language.get_lang(ft) or ft
	if not pcall(vim.treesitter.start, buf, lang) then
		vim.bo[buf].syntax = ft
	end
end

---@class PrettyHoverFloatOpts
---@field lines string[]
---@field hl? { line: integer, col_end: integer, group: string }[]
---@field ft string               filetype used for highlighting ("markdown", source ft, "text")
---@field cfg table               plugin options
---@field source_buf integer      buffer the hover was requested from
---@field on_close? fun()         called once when the float closes

---@param opts PrettyHoverFloatOpts
---@return integer buf, integer win
function M.open(opts)
	M.close()
	api.nvim_clear_autocmds({ group = augroup })

	local cfg = opts.cfg
	local buf = api.nvim_create_buf(false, true)
	api.nvim_buf_set_lines(buf, 0, -1, false, opts.lines)
	vim.bo[buf].modifiable = false
	vim.bo[buf].bufhidden = "wipe"

	local width, height = size(opts.lines, cfg)
	local wincfg = vim.lsp.util.make_floating_popup_options(width, height, {
		border = cfg.border,
		relative = "cursor",
		focusable = true,
	})
	local win = api.nvim_open_win(buf, true, wincfg)
	M.win, M.buf = win, buf

	vim.wo[win].wrap = cfg.wrap and true or false
	vim.wo[win].linebreak = true
	vim.wo[win].conceallevel = 2
	vim.wo[win].concealcursor = "n"
	vim.wo[win].foldenable = false
	start_highlight(buf, opts.ft)

	for _, h in ipairs(opts.hl or {}) do
		local text = opts.lines[h.line + 1] or ""
		local col_end = (h.col_end == -1 or h.col_end > #text) and #text or h.col_end
		api.nvim_buf_set_extmark(buf, hl_ns, h.line, 0, { end_col = col_end, hl_group = "PH" .. h.group })
	end

	local map_opts = { buffer = buf, silent = true, nowait = true }
	for _, key in ipairs({ "q", "<Esc>", "<C-c>" }) do
		vim.keymap.set("n", key, M.close, map_opts)
	end

	-- Going back to the source window and moving (or hiding it) closes the float.
	if api.nvim_buf_is_valid(opts.source_buf) then
		api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "InsertCharPre", "BufHidden" }, {
			group = augroup,
			buffer = opts.source_buf,
			callback = function()
				if api.nvim_get_current_win() ~= win then
					M.close()
				end
			end,
		})
	end

	api.nvim_create_autocmd("WinClosed", {
		group = augroup,
		pattern = tostring(win),
		once = true,
		callback = function()
			api.nvim_clear_autocmds({ group = augroup })
			if M.win == win then
				M.win, M.buf = nil, nil
			end
			if opts.on_close then
				opts.on_close()
			end
		end,
	})

	return buf, win
end

return M

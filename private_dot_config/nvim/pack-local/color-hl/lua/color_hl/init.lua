-- color_hl: highlight #RGB/#RGBA/#RRGGBB and color names with their own color.
-- Replaces nvim-colorizer.lua (same defaults). Works through a decoration provider,
-- so only lines that are being drawn are processed and nothing is stored on disk.
local api = vim.api
local parse = require("color_hl.parse")

local M = {}

local ns = api.nvim_create_namespace("color_hl")

M.defaults = {
	names = true,
	RGB = true,
	RGBA = true,
	RRGGBB = true,
	-- Skip buffers where an attached LSP client already provides document colors.
	-- Off by default: some servers (e.g. lua_ls) only color certain strings, so
	-- skipping would lose highlights compared to colorizer. Overlaps look identical.
	skip_lsp_color_buffers = false,
	-- Buffers with these 'buftype' values are never highlighted.
	exclude_buftypes = { terminal = true, prompt = true },
	-- Lines longer than this are skipped (minified files).
	max_line_len = 4000,
}

M.options = vim.deepcopy(M.defaults)
M.enabled = true

---@type table<integer, { cache: table<string, table>, size: integer, lsp_colors: boolean|nil }>
local state = {}
local CACHE_MAX = 2000 -- distinct line texts cached per buffer

---@type table<string, string> hex -> highlight group
local groups = {}

---@param hex string
---@return string
local function group_for(hex)
	local name = groups[hex]
	if not name then
		name = "ColorHl_" .. hex
		api.nvim_set_hl(0, name, { fg = parse.contrast_fg(hex), bg = "#" .. hex })
		groups[hex] = name
	end
	return name
end

---@param buf integer
local function buffer_enabled(buf)
	local st = state[buf]
	if not st then
		return false
	end
	if M.options.skip_lsp_color_buffers then
		if st.lsp_colors == nil then
			st.lsp_colors = #vim.lsp.get_clients({ bufnr = buf, method = "textDocument/documentColor" }) > 0
		end
		if st.lsp_colors then
			return false
		end
	end
	return true
end

---@param st table
---@param line string
local function matches_for(st, line)
	local m = st.cache[line]
	if not m then
		m = parse.parse_line(line, M.options)
		if st.size >= CACHE_MAX then
			st.cache, st.size = {}, 0
		end
		st.cache[line] = m
		st.size = st.size + 1
	end
	return m
end

local function on_win(_, _, buf, toprow, botrow)
	if not M.enabled or not buffer_enabled(buf) then
		return false
	end
	local st = state[buf]
	local lines = api.nvim_buf_get_lines(buf, toprow, botrow + 1, false)
	local max_len = M.options.max_line_len
	for i, line in ipairs(lines) do
		if #line > 0 and #line <= max_len then
			for _, m in ipairs(matches_for(st, line)) do
				api.nvim_buf_set_extmark(buf, ns, toprow + i - 1, m[1], {
					end_col = m[2],
					hl_group = group_for(m[3]),
					ephemeral = true,
					priority = 150,
				})
			end
		end
	end
	return false
end

---@param buf? integer
function M.attach(buf)
	buf = (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
	if M.options.exclude_buftypes[vim.bo[buf].buftype] then
		return
	end
	state[buf] = state[buf] or { cache = {}, size = 0 }
end

---@param buf? integer
function M.detach(buf)
	buf = (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
	state[buf] = nil
end

function M.is_attached(buf)
	return state[(buf == nil or buf == 0) and api.nvim_get_current_buf() or buf] ~= nil
end

function M.toggle()
	M.enabled = not M.enabled
	vim.cmd.redraw({ bang = true })
	vim.notify("color-hl " .. (M.enabled and "enabled" or "disabled"))
end

---@param opts? table
function M.setup(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
	api.nvim_set_decoration_provider(ns, { on_win = on_win })
	api.nvim_create_user_command("ColorHlToggle", M.toggle, { desc = "Toggle color highlighting (color-hl)" })

	local group = api.nvim_create_augroup("color_hl", { clear = true })
	api.nvim_create_autocmd("FileType", {
		group = group,
		callback = function(ev)
			M.attach(ev.buf)
		end,
	})
	api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, {
		group = group,
		callback = function(ev)
			state[ev.buf] = nil
		end,
	})
	api.nvim_create_autocmd({ "LspAttach", "LspDetach" }, {
		group = group,
		callback = function(ev)
			if state[ev.buf] then
				state[ev.buf].lsp_colors = nil
			end
		end,
	})
	-- :colorscheme runs :hi clear, which drops our groups.
	api.nvim_create_autocmd("ColorScheme", {
		group = group,
		callback = function()
			groups = {}
		end,
	})

	-- Buffers that already have a filetype when setup runs.
	for _, buf in ipairs(api.nvim_list_bufs()) do
		if api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype ~= "" then
			M.attach(buf)
		end
	end
end

-- Exposed for tests.
M._ns = ns

return M

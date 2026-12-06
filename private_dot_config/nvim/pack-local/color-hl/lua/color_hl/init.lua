-- color_hl: highlight #RGB/#RGBA/#RRGGBB and color names with their own color.
-- Replaces nvim-colorizer.lua (same defaults). Works through a decoration provider:
-- marks are set in on_range, which Neovim only calls for rows it actually draws
-- (rows hidden in closed folds are skipped). Nothing is stored on disk.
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

-- Per-buffer state: presence = attached; `lsp_colors` caches whether an attached
-- client provides document colors (only used with skip_lsp_color_buffers).
---@type table<integer, { lsp_colors: boolean|nil }>
local state = {}

-- Parse cache shared by all buffers, keyed by line text (results do not depend on
-- the buffer). Two generations: when `cache_new` is full it becomes `cache_old` and
-- the previous old one is dropped, so lines in use survive a rotation. Bounded to
-- 2 * CACHE_LINES entries and about 2 * CACHE_BYTES bytes of line text.
local CACHE_LINES = 2048
local CACHE_BYTES = 1024 * 1024
local NO_MATCHES = {} -- shared result for lines without colors; never modified
local cache_new, cache_old = {}, {}
local new_lines, new_bytes = 0, 0

local function cache_clear()
	cache_new, cache_old, new_lines, new_bytes = {}, {}, 0, 0
end

---@param line string
---@return { [1]: integer, [2]: integer, [3]: string }[]
local function matches_for(line)
	local m = cache_new[line]
	if m then
		return m
	end
	m = cache_old[line]
	if not m then
		m = parse.parse_line(line, M.options)
		if #m == 0 then
			m = NO_MATCHES
		end
	end
	if new_lines >= CACHE_LINES or new_bytes >= CACHE_BYTES then
		cache_old, cache_new, new_lines, new_bytes = cache_new, {}, 0, 0
	end
	cache_new[line] = m
	new_lines = new_lines + 1
	new_bytes = new_bytes + #line
	return m
end

-- Highlight groups: one per color, named `ColorHl_<rrggbb>`, at most GROUP_MAX.
-- Neovim never frees a group name and stops creating groups at about 20000 (E849),
-- so once the pool is full the least-recently-used group is recolored and reused
-- for the new color (its name then no longer matches its color). Marks are
-- ephemeral and set again on every redraw, so this is safe while far fewer than
-- GROUP_MAX colors are on screen at once.
local GROUP_MAX = 2048

---@class ColorHlGroup
---@field name string
---@field hex string            color the group currently has
---@field gen integer           colorscheme generation it was defined in
---@field newer ColorHlGroup|nil
---@field older ColorHlGroup|nil

---@type table<string, ColorHlGroup> hex -> group
local groups = {}
local group_count = 0
---@type ColorHlGroup|nil, ColorHlGroup|nil  ends of the recently-used list
local newest, oldest
-- Bumped on ColorScheme (`:hi clear` resets every group); groups from an older
-- generation are redefined the next time they are used.
local generation = 0

---@param g ColorHlGroup
local function define(g)
	api.nvim_set_hl(0, g.name, { fg = parse.contrast_fg(g.hex), bg = "#" .. g.hex })
	g.gen = generation
end

---@param g ColorHlGroup
local function unlink(g)
	if g.newer then
		g.newer.older = g.older
	else
		newest = g.older
	end
	if g.older then
		g.older.newer = g.newer
	else
		oldest = g.newer
	end
	g.newer, g.older = nil, nil
end

---@param g ColorHlGroup
local function push_newest(g)
	g.older = newest
	if newest then
		newest.newer = g
	else
		oldest = g
	end
	newest = g
end

---@param hex string
---@return string group name
local function group_for(hex)
	local g = groups[hex]
	if g then
		if g ~= newest then
			unlink(g)
			push_newest(g)
		end
		if g.gen ~= generation then
			define(g)
		end
		return g.name
	end
	if group_count < GROUP_MAX then
		group_count = group_count + 1
		g = { name = "ColorHl_" .. hex, hex = hex, gen = -1 }
	else
		g = oldest --[[@as ColorHlGroup]]
		unlink(g)
		groups[g.hex] = nil
		g.hex = hex
	end
	groups[hex] = g
	push_newest(g)
	define(g)
	return g.name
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

-- Called once per window redraw: only decides whether on_range runs for it.
local function on_win(_, _, buf)
	return M.enabled and buffer_enabled(buf)
end

-- Called for each range Neovim draws, normally one whole row ({row, 0} to {row + 1, 0});
-- a range can also cover part of a row (e.g. horizontal scroll, long wrapped line).
-- Marks set here last for the rest of the window's redraw.
local function on_range(_, _, buf, srow, scol, erow, ecol)
	local last = (ecol == 0 and erow > srow) and erow - 1 or erow
	local lines = api.nvim_buf_get_lines(buf, srow, last + 1, false)
	local max_len = M.options.max_line_len
	for i = 1, #lines do
		local line = lines[i]
		local len = #line
		if len > 0 and len <= max_len then
			local matches = matches_for(line)
			if matches ~= NO_MATCHES then
				local row = srow + i - 1
				local from = row == srow and scol or 0
				local to = (row == erow and ecol > 0) and ecol or len
				for _, m in ipairs(matches) do
					if m[2] > from and m[1] < to then
						api.nvim_buf_set_extmark(buf, ns, row, m[1], {
							end_col = m[2],
							hl_group = group_for(m[3]),
							ephemeral = true,
							priority = 150,
						})
					end
				end
			end
		end
	end
end

---@param buf? integer
function M.attach(buf)
	buf = (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
	if M.options.exclude_buftypes[vim.bo[buf].buftype] then
		return
	end
	state[buf] = state[buf] or {}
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
	cache_clear() -- parse results depend on the options
	api.nvim_set_decoration_provider(ns, { on_win = on_win, on_range = on_range })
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
	-- :colorscheme runs :hi clear, which resets our groups (the names stay defined).
	api.nvim_create_autocmd("ColorScheme", {
		group = group,
		callback = function()
			generation = generation + 1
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
M._GROUP_MAX = GROUP_MAX
M._on_win = on_win
M._on_range = on_range
M._matches_for = matches_for
function M._group_count()
	return group_count
end
function M._cache_size()
	local n = new_lines
	for _ in pairs(cache_old) do
		n = n + 1
	end
	return n
end

return M

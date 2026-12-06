-- Extmark rendering of one line from cached scan / table data.
local K = require("md_render.scan").K
local backend = require("md_render.backend")
local util = require("pack_local.util")

local api = vim.api
local M = {}

M.ns = api.nvim_create_namespace("md_render")
local ns = M.ns

local cfg -- set by init.setup

function M.configure(c)
	cfg = c
end

local function mark(buf, row, col, opts)
	opts.strict = false
	pcall(api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

-- Language label icons by fence info string. Info strings are buffer text (anything can
-- appear), so the cache is bounded: reset when it holds ICON_CACHE_MAX entries.
local ICON_CACHE_MAX = 256
local icon_cache, icon_cache_size = {}, 0
local function language_icon(lang)
	if not cfg.code.language_icons or lang == "" then
		return nil
	end
	if icon_cache[lang] ~= nil then
		return icon_cache[lang] or nil
	end
	if icon_cache_size >= ICON_CACHE_MAX then
		icon_cache, icon_cache_size = {}, 0
	end
	icon_cache_size = icon_cache_size + 1
	local icon, hl
	local ok_mini, mini = pcall(require, "mini.icons")
	if ok_mini and mini.get then
		local ok, i, h = pcall(mini.get, "filetype", vim.filetype.match({ filename = "x." .. lang }) or lang)
		if ok then
			icon, hl = i, h
		end
	end
	if not icon then
		local ok_dev, dev = pcall(require, "nvim-web-devicons")
		if ok_dev then
			local ok, i, h = pcall(dev.get_icon_by_filetype, lang)
			if ok then
				icon, hl = i, h
			end
		end
	end
	icon_cache[lang] = icon and { icon, hl } or false
	return icon_cache[lang] or nil
end

local function pad_to(text, width)
	local w = vim.fn.strdisplaywidth(text)
	if w < width then
		return text .. string.rep(" ", width - w)
	end
	return text
end

local function list_level(line, col)
	local prefix = line:sub(1, col)
	local tabs = select(2, prefix:gsub("\t", ""))
	local spaces = select(2, prefix:gsub(" ", ""))
	return tabs + math.floor(spaces / 2)
end

local function render_links(buf, row, line)
	if not line:find("[", 1, true) then
		return
	end
	local flat = backend.links(line)
	for k = 1, #flat, 2 do
		local icon = flat[k + 1] == 2 and cfg.link.image or cfg.link.icon
		mark(buf, row, flat[k], { virt_text = { { icon, "MdRenderLink" } }, virt_text_pos = "inline" })
	end
end

local function render_quote_bars(buf, row, line, c1, hl)
	local k = c1 + 1
	while k <= #line do
		local b = line:byte(k)
		if b == 62 then
			mark(buf, row, k - 1, { virt_text = { { cfg.quote.icon, hl } }, virt_text_pos = "overlay" })
		elseif b ~= 32 then
			break
		end
		k = k + 1
	end
end

local function pad_mark(buf, row, col, count)
	mark(buf, row, col, {
		virt_text = { { string.rep(cfg.table.pad_char, count), "MdRenderTablePad" } },
		virt_text_pos = "inline",
	})
end

--- Render padding (and link icons) for one table row.
--- Added characters are inline virtual text in their own colours: `-` on delimiter rows
--- (MdRenderTableDelim), `table.pad_char` in cells (MdRenderTablePad), placed against
--- the cell's text (ts/te) so the cell's own spaces stay around it: `| a___ |`.
local function render_table_row(buf, row, layout, anti)
	local cells = layout.rows[row - layout.s]
	if not cells then
		return
	end
	for ci, c in ipairs(cells) do
		local W = layout.W[ci] or 0
		local pad = W - (anti and c.wr or c.wc)
		if pad > 0 then
			if c.kind == 1 then
				local col = c.dash >= 0 and c.dash or c.ce
				mark(buf, row, col, {
					virt_text = { { string.rep("-", pad), "MdRenderTableDelim" } },
					virt_text_pos = "inline",
				})
			else
				local align = layout.aligns[ci] or 0
				local left, right = 0, pad
				if align == 3 then
					left, right = pad, 0
				elseif align == 2 then
					left = math.floor(pad / 2)
					right = pad - left
				end
				if c.ts == c.te then
					pad_mark(buf, row, c.ts, pad) -- blank cell: one run
				else
					if left > 0 then
						pad_mark(buf, row, c.ts, left)
					end
					if right > 0 then
						pad_mark(buf, row, c.te, right)
					end
				end
			end
		end
		if not anti then
			for _, lk in ipairs(c.links) do
				local icon = lk[2] == 2 and cfg.link.image or cfg.link.icon
				mark(buf, row, lk[1], { virt_text = { { icon, "MdRenderLink" } }, virt_text_pos = "inline" })
			end
		end
	end
end

--- Render one line. `st` is the buffer state from init.lua; `anti` = cursor line.
function M.line(buf, st, row, anti)
	api.nvim_buf_clear_namespace(buf, ns, row, row + 1)
	local b = row * 4
	local kind = st.info[b + 1]
	if kind == nil then
		return
	end
	local aux, c1, c2 = st.info[b + 2], st.info[b + 3], st.info[b + 4]
	if kind == K.NONE or kind == K.FRONT then
		if not anti and kind == K.NONE then
			render_links(buf, row, api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "")
		end
		return
	end
	if kind == K.TABLE then
		local layout = st.layout_for(row)
		if layout then
			render_table_row(buf, row, layout, anti)
		end
		return
	end
	if kind == K.FENCE_BODY then
		mark(buf, row, 0, { line_hl_group = "MdRenderCode" })
		return
	end
	local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""

	if kind == K.HEADING then
		local level = math.max(1, math.min(6, aux))
		mark(buf, row, 0, { line_hl_group = "MdRenderH" .. level .. "Bg" })
		if not anti then
			local w = c2 - c1 + ((line:byte(c2 + 1) == 32) and 1 or 0)
			local icon = cfg.heading.icons[level] or ""
			local iw = vim.fn.strdisplaywidth(icon)
			local text = (iw < w) and (string.rep(" ", w - iw) .. icon) or icon
			mark(buf, row, c1, { virt_text = { { text, "MdRenderH" .. level } }, virt_text_pos = "overlay" })
			render_links(buf, row, line)
		end
	elseif kind == K.FENCE_OPEN then
		mark(buf, row, 0, { line_hl_group = "MdRenderCode" })
		if not anti then
			local lang = util.sanitize(line:sub(c2 + 1):match("^(%S+)") or "")
			local chunks = {}
			local icon = language_icon(lang)
			if icon then
				chunks[#chunks + 1] = { icon[1] .. " ", icon[2] or "MdRenderCodeInfo" }
			end
			chunks[#chunks + 1] = { lang, "MdRenderCodeInfo" }
			local label = (icon and (icon[1] .. " ") or "") .. lang
			local width = vim.fn.strdisplaywidth(line:sub(c1 + 1))
			local fill = width - vim.fn.strdisplaywidth(label)
			if fill > 0 then
				chunks[#chunks + 1] = { string.rep(" ", fill), "MdRenderCode" }
			end
			mark(buf, row, c1, { virt_text = chunks, virt_text_pos = "overlay" })
		end
	elseif kind == K.FENCE_CLOSE then
		mark(buf, row, 0, { line_hl_group = "MdRenderCode" })
		if not anti then
			mark(buf, row, c1, { virt_text = { { string.rep(" ", c2 - c1), "MdRenderCode" } }, virt_text_pos = "overlay" })
		end
	elseif anti then
		return
	elseif kind == K.LIST then
		if aux ~= 0 then
			local icons = cfg.bullet.icons
			local icon = icons[(list_level(line, c1) % #icons) + 1]
			mark(buf, row, c1, { virt_text = { { icon, "MdRenderBullet" } }, virt_text_pos = "overlay" })
		end
		render_links(buf, row, line)
	elseif kind == K.CHECKBOX then
		local state = cfg.checkbox.states[string.char(aux)]
		if state then
			mark(buf, row, c1, { end_col = c2 + 3, conceal = "" })
			mark(buf, row, c1, { virt_text = { { state.icon, state.hl } }, virt_text_pos = "inline" })
		end
		render_links(buf, row, line)
	elseif kind == K.QUOTE or kind == K.CALLOUT then
		local co = cfg.callouts[aux]
		local hl = (aux > 0 and co) and co.hl or "MdRenderQuote"
		render_quote_bars(buf, row, line, c1, hl)
		if kind == K.CALLOUT and co then
			local close = line:find("]", c2 + 1, true)
			if close then
				local name = line:sub(c2 + 3, close - 1)
				local title = name:sub(1, 1):upper() .. name:sub(2):lower()
				local text = pad_to(co.icon .. " " .. title, close - c2)
				mark(buf, row, c2, { virt_text = { { text, co.hl } }, virt_text_pos = "overlay" })
			end
		end
		render_links(buf, row, line)
	elseif kind == K.HR then
		-- No wider than the widest window showing the buffer (re-rendered on WinResized).
		local width = 0
		for _, win in ipairs(vim.fn.win_findbuf(buf)) do
			width = math.max(width, api.nvim_win_get_width(win))
		end
		width = math.min(cfg.hr.width, width > 0 and width or cfg.hr.width)
		mark(buf, row, c1, {
			virt_text = { { string.rep(cfg.hr.char, width), "MdRenderDash" } },
			virt_text_pos = "overlay",
		})
	end
end

return M

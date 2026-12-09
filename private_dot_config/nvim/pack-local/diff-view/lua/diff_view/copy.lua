-- `y` in the file tree: 2x2 "Copy path" modal (specs/copy-path.md).
local api = vim.api
local util = require("diff_view.util")

local M = {}

local ns = api.nvim_create_namespace("diff_view_copy")

--- The four values for a repo-relative path.
---@return string[] { relative, absolute, name, stem }
function M.values(root, rel)
	local name = vim.fs.basename(rel)
	local stem = name:match("^(.+)%.[^.]+$") or name
	return { rel, root .. "/" .. rel, name, stem }
end

--- Copy `value` to + and " registers; returns the notification text.
function M.copy(value)
	vim.fn.setreg('"', value)
	local ok = pcall(vim.fn.setreg, "+", value)
	local has_clip = ok and vim.fn.has("clipboard") == 1 and vim.g.loaded_clipboard_provider ~= nil
	if not has_clip then
		has_clip = ok and pcall(vim.fn.getreg, "+") and vim.fn.has("clipboard") == 1
	end
	local shown = util.sanitize(value)
	if has_clip then
		return "Copied: " .. shown
	end
	return "Copied to the \" register (no clipboard provider): " .. shown
end

--- Open the modal over `anchor_win` for `rel` (file or folder path).
---@param anchor_win integer
---@param root string
---@param rel string
---@param is_dir boolean
function M.open(anchor_win, root, rel, is_dir)
	local values = M.values(root, rel)
	if is_dir then
		values[4] = values[3]
	end
	local labels = { "Relative", "Absolute", "Name, with .ext", "Name, no .ext" }
	if is_dir then
		labels[3], labels[4] = "Folder name", "Folder name"
	end
	local win_w = api.nvim_win_get_width(anchor_win)
	local cell_w = math.max(14, math.min(40, math.floor((math.max(win_w, 40) - 5) / 2)))
	local function cell(i)
		return util.shorten_middle(util.sanitize(values[i]), cell_w)
	end
	local function pad(s)
		return s .. string.rep(" ", cell_w - api.nvim_strwidth(s))
	end
	local lines = {
		" " .. pad(labels[1]) .. "  " .. pad(labels[2]),
		" " .. pad(cell(1)) .. "  " .. pad(cell(2)),
		"",
		" " .. pad(labels[3]) .. "  " .. pad(labels[4]),
		" " .. pad(cell(3)) .. "  " .. pad(cell(4)),
	}
	local buf = util.scratch()
	util.set_lines(buf, lines)
	local width = cell_w * 2 + 3
	local height = #lines
	local apos = api.nvim_win_get_position(anchor_win)
	local ah = api.nvim_win_get_height(anchor_win)
	local win = api.nvim_open_win(buf, true, {
		relative = "editor",
		row = apos[1] + math.max(0, math.floor((ah - height) / 2)),
		col = apos[2] + math.max(0, math.floor((win_w - width) / 2)),
		width = width,
		height = height,
		style = "minimal",
		border = "rounded",
		title = " Copy path ",
		title_pos = "center",
		zindex = 60,
	})
	vim.wo[win].cursorline = false
	local sel = 1 -- 1 2 / 3 4
	local function draw()
		api.nvim_buf_clear_namespace(buf, ns, 0, -1)
		for i = 1, 4 do
			local row = (i <= 2) and 1 or 4
			local col_cells = (i % 2 == 1) and 1 or (1 + cell_w + 2)
			-- byte offsets per line: a value shortened with "…" (3 bytes, 1 cell) shifts
			-- its line's bytes, so the label line cannot reuse the value line's offsets
			local label_line, value_line = lines[row], lines[row + 1]
			local ls = vim.str_byteindex(label_line, "utf-32", col_cells, false)
			api.nvim_buf_set_extmark(buf, ns, row - 1, ls, {
				end_col = math.min(#label_line, ls + #pad(labels[i])),
				hl_group = "DiffViewDim",
			})
			if i == sel then
				local vs = vim.str_byteindex(value_line, "utf-32", col_cells, false)
				local ve = math.min(#value_line, vs + #pad(cell(i)))
				api.nvim_buf_set_extmark(buf, ns, row, vs, { end_col = ve, hl_group = "DiffViewModalSelected" })
			end
		end
		pcall(api.nvim_win_set_cursor, win, { (sel <= 2) and 2 or 5, 0 })
	end
	local closed = false
	local function close()
		if closed then
			return
		end
		closed = true
		if api.nvim_win_is_valid(win) then
			api.nvim_win_close(win, true)
		end
		if api.nvim_win_is_valid(anchor_win) then
			pcall(api.nvim_set_current_win, anchor_win)
		end
	end
	local function move(dc, dr)
		local c = (sel - 1) % 2
		local r = math.floor((sel - 1) / 2)
		c = math.max(0, math.min(1, c + dc))
		r = math.max(0, math.min(1, r + dr))
		sel = r * 2 + c + 1
		draw()
	end
	local function pick()
		local value = values[sel]
		close()
		util.notify(M.copy(value))
	end
	local function map(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true })
	end
	map("h", function()
		move(-1, 0)
	end)
	map("<Left>", function()
		move(-1, 0)
	end)
	map("l", function()
		move(1, 0)
	end)
	map("<Right>", function()
		move(1, 0)
	end)
	map("j", function()
		move(0, 1)
	end)
	map("<Down>", function()
		move(0, 1)
	end)
	map("k", function()
		move(0, -1)
	end)
	map("<Up>", function()
		move(0, -1)
	end)
	map("<CR>", pick)
	map("o", pick)
	map("<Esc>", close)
	map("q", close)
	for _, k in ipairs({ "i", "a", "I", "A", "O", "c", "C", "s", "S", "x", "X", "d", "D", "p", "P", "r", "R", "J", "u", "<C-r>", "v", "V", "<C-v>", "w", "b", "e", "0", "$", "G", "gg" }) do
		map(k, "<Nop>")
	end
	api.nvim_create_autocmd("WinLeave", {
		buffer = buf,
		once = true,
		callback = function()
			vim.schedule(close)
		end,
	})
	draw()
	return { win = win, buf = buf, close = close, select = function(i)
		sel = i
		draw()
	end, pick = pick, selected = function()
		return sel
	end }
end

return M

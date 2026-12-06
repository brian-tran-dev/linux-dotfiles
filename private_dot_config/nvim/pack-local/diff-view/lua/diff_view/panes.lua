-- Simple read-only main-area panes: messages ("No changes", "Binary file", ...) and
-- the folder summary (specs/file-tree.md "Folder summary").
local api = vim.api
local util = require("diff_view.util")
local marks = require("diff_view.marks")

local M = {}

local ns = api.nvim_create_namespace("diff_view_panes")

--- Scratch buffer showing message lines (first line as title).
---@param lines string[]
---@param name? string
function M.message(lines, name)
	local buf = util.scratch(name or "message")
	local out = {}
	for i, l in ipairs(lines) do
		out[i] = util.sanitize(l)
	end
	util.set_lines(buf, out)
	if #out > 0 then
		api.nvim_buf_set_extmark(buf, ns, 0, 0, { end_row = 0, end_col = #out[1], hl_group = "DiffViewTitle" })
	end
	for i = 2, #out do
		api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_row = i - 1, end_col = #out[i], hl_group = "DiffViewDim" })
	end
	return buf
end

local function human(n)
	if not n then
		return "?"
	end
	if n < 1024 then
		return n .. " B"
	elseif n < 1024 * 1024 then
		return ("%.1f KB"):format(n / 1024)
	end
	return ("%.1f MB"):format(n / 1024 / 1024)
end
M.human_size = human

local BAR = 24

--- Folder summary buffer for dir node `idx`.
---@param tree DVTree
---@param idx integer
---@param root string
---@param width integer
function M.summary(tree, idx, root, width)
	local dir = tree.nodes[idx]
	local files = {}
	for _, k in ipairs(tree:files_in(idx)) do
		files[#files + 1] = tree.nodes[k]
	end
	local read = 0
	local maxtotal = 1
	for _, n in ipairs(files) do
		if marks.is_marked(root, n.file) then
			read = read + 1
		end
		maxtotal = math.max(maxtotal, (n.file.added or 0) + (n.file.removed or 0))
	end
	local lines, hls = {}, {}
	local header = ("%s/  ·  %d file%s  ·  +%d −%d  ·  %d/%d read"):format(
		util.sanitize(dir.path),
		#files,
		#files == 1 and "" or "s",
		dir.added,
		dir.removed,
		read,
		#files
	)
	lines[1] = header
	hls[1] = { { 0, #header, "DiffViewTitle" } }
	lines[2] = ""
	hls[2] = {}
	local prefix = dir.path .. "/"
	local name_w = 0
	local names = {}
	for i, n in ipairs(files) do
		local rel = n.file.path
		if rel:sub(1, #prefix) == prefix then
			rel = rel:sub(#prefix + 1)
		end
		names[i] = util.sanitize(rel)
		name_w = math.max(name_w, api.nvim_strwidth(names[i]))
	end
	name_w = math.min(name_w, math.max(20, width - BAR - 24))
	for i, n in ipairs(files) do
		local f = n.file
		local row_hl = {}
		local st = f.status or ""
		local text = st .. " "
		for c = 1, #st do
			local ch = st:sub(c, c)
			if ch ~= " " then
				local g = (f.kind == "conflict" and "DiffViewStatusConflict")
					or (ch == "?" and "DiffViewStatusUntracked")
					or ((f.kind == "working" and c == 2) and "DiffViewStatusUnstaged")
					or "DiffViewStatusStaged"
				row_hl[#row_hl + 1] = { c - 1, c, g }
			end
		end
		local name = util.shorten_middle(names[i], name_w)
		text = text .. name .. string.rep(" ", name_w - api.nvim_strwidth(name)) .. "  "
		local a, r = f.added or 0, f.removed or 0
		local counts = f.binary and "bin" or ("+" .. a .. " −" .. r)
		local cstart = #text
		text = text .. counts .. string.rep(" ", math.max(1, 12 - api.nvim_strwidth(counts)))
		if not f.binary then
			local plus = "+" .. a
			row_hl[#row_hl + 1] = { cstart, cstart + #plus, "DiffViewCountAdd" }
			row_hl[#row_hl + 1] = { cstart + #plus + 1, cstart + #counts, "DiffViewCountDelete" }
		end
		local ga = math.floor(a / maxtotal * BAR + 0.5)
		local gr = math.floor(r / maxtotal * BAR + 0.5)
		if a > 0 and ga == 0 then
			ga = 1
		end
		if r > 0 and gr == 0 then
			gr = 1
		end
		local bstart = #text
		local green = string.rep("■", ga)
		local red = string.rep("■", gr)
		text = text .. green .. red
		if ga > 0 then
			row_hl[#row_hl + 1] = { bstart, bstart + #green, "DiffViewCountAdd" }
		end
		if gr > 0 then
			row_hl[#row_hl + 1] = { bstart + #green, bstart + #green + #red, "DiffViewCountDelete" }
		end
		if f.old_path then
			local s = "  ← " .. util.sanitize(f.old_path)
			row_hl[#row_hl + 1] = { #text, #text + #s, "DiffViewOldPath" }
			text = text .. s
		end
		if marks.is_marked(root, f) then
			table.insert(row_hl, 1, { 0, -1, "DiffViewMarked" })
		end
		lines[#lines + 1] = text
		hls[#hls + 1] = row_hl
	end
	local buf = util.scratch("summary/" .. dir.path)
	util.set_lines(buf, lines)
	for r, row_hl in ipairs(hls) do
		for _, h in ipairs(row_hl) do
			if h[2] < 0 then
				api.nvim_buf_set_extmark(buf, ns, r - 1, 0, {
					end_row = r,
					end_col = 0,
					hl_group = h[3],
					hl_eol = true,
					priority = 90,
				})
			else
				api.nvim_buf_set_extmark(buf, ns, r - 1, h[1], { end_col = h[2], hl_group = h[3], priority = 100 })
			end
		end
	end
	return buf
end

return M

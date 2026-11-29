-- Native folding that mirrors the previous nvim-ufo setup:
--   * provider: treesitter, falling back to indent when the buffer has no parser
--   * folded line keeps its syntax highlighting and ends with " ⋯ " (Comment)
--   * opening a fold briefly highlights the opened range (400 ms, like ufo)
--   * foldlevel 99 / no fold column; zR / zM open/close everything without
--     changing 'foldlevel' (ufo.openAllFolds / ufo.closeAllFolds)
local api = vim.api

vim.o.foldcolumn = "0"
vim.o.foldlevel = 99
vim.o.foldlevelstart = 99
vim.o.foldenable = true
vim.opt.fillchars:append({ fold = " " })

api.nvim_set_hl(0, "FoldEllipsis", { default = true, link = "Comment" })
api.nvim_set_hl(0, "FoldOpened", { default = true, link = "Folded" })

local M = {}

---@param buf integer
---@return vim.treesitter.LanguageTree|nil
local function parser_for(buf)
	local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
	return ok and parser or nil
end

--- Pick the fold provider for a window showing `buf`.
local function apply(win, buf)
	if not api.nvim_win_is_valid(win) or vim.bo[buf].buftype ~= "" then
		return
	end
	local wo = vim.wo[win][0]
	if parser_for(buf) then
		wo.foldmethod = "expr"
		wo.foldexpr = "v:lua.vim.treesitter.foldexpr()"
	else
		wo.foldmethod = "indent"
	end
	wo.foldtext = "v:lua.require'config.fold'.foldtext()"
end

local group = api.nvim_create_augroup("config_fold", { clear = true })
api.nvim_create_autocmd({ "FileType", "BufWinEnter" }, {
	group = group,
	callback = function(ev)
		-- Defer so the treesitter FileType handler (which may start/install a parser) runs first.
		vim.schedule(function()
			if not api.nvim_buf_is_valid(ev.buf) then
				return
			end
			for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
				apply(win, ev.buf)
			end
		end)
	end,
})

--- Highlight ranges (byte columns) of one buffer row from treesitter captures.
---@return { [1]: integer, [2]: integer, [3]: string }[]
local function line_highlights(buf, row)
	local parser = parser_for(buf)
	local out = {}
	if not parser then
		return out
	end
	parser:for_each_tree(function(tree, ltree)
		local query = vim.treesitter.query.get(ltree:lang(), "highlights")
		if not query then
			return
		end
		for id, node in query:iter_captures(tree:root(), buf, row, row + 1) do
			local name = query.captures[id]
			if name ~= "spell" and name ~= "nospell" and name:sub(1, 1) ~= "_" then
				local sr, sc, er, ec = node:range()
				if sr <= row and er >= row then
					local s = sr < row and 0 or sc
					local e = er > row and math.huge or ec
					out[#out + 1] = { s, e, "@" .. name .. "." .. ltree:lang() }
				end
			end
		end
	end)
	return out
end

--- 'foldtext': the fold's first line with syntax highlighting, then " ⋯ ".
function M.foldtext()
	local buf = api.nvim_get_current_buf()
	local row = vim.v.foldstart - 1
	local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
	local tab = string.rep(" ", vim.bo[buf].tabstop)

	-- Per-byte highlight group; later captures win, like the highlighter.
	local hl = {}
	for _, r in ipairs(line_highlights(buf, row)) do
		for i = r[1] + 1, math.min(r[2], #line) do
			hl[i] = r[3]
		end
	end

	local chunks, cur_text, cur_hl = {}, {}, nil
	local function flush()
		if #cur_text > 0 then
			chunks[#chunks + 1] = { table.concat(cur_text), cur_hl or "Normal" }
		end
		cur_text = {}
	end
	for i = 1, #line do
		local ch = line:sub(i, i)
		if hl[i] ~= cur_hl then
			flush()
			cur_hl = hl[i]
		end
		cur_text[#cur_text + 1] = ch == "\t" and tab or ch
	end
	flush()
	chunks[#chunks + 1] = { " ⋯ ", "FoldEllipsis" }
	return chunks
end

-- Briefly highlight a fold after it is opened (ufo's open_fold_hl_timeout = 400).
local ns = api.nvim_create_namespace("config_fold_opened")
local function flash(buf, first, last)
	api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	api.nvim_buf_set_extmark(buf, ns, first - 1, 0, {
		end_row = last,
		end_col = 0,
		hl_group = "FoldOpened",
		hl_eol = true,
		priority = 1000,
	})
	vim.defer_fn(function()
		if api.nvim_buf_is_valid(buf) then
			api.nvim_buf_clear_namespace(buf, ns, 0, -1)
		end
	end, 400)
end

for _, key in ipairs({ "zo", "zO", "za", "zA", "zv" }) do
	vim.keymap.set("n", key, function()
		local lnum = vim.fn.line(".")
		local first, last = vim.fn.foldclosed(lnum), vim.fn.foldclosedend(lnum)
		vim.cmd("normal! " .. vim.v.count1 .. key)
		if first ~= -1 and vim.fn.foldclosed(lnum) == -1 then
			flash(api.nvim_get_current_buf(), first, last)
		end
	end, { desc = "Fold: " .. key })
end

vim.keymap.set("n", "zR", "<Cmd>silent! %foldopen!<CR>", { desc = "Open all folds" })
vim.keymap.set("n", "zM", "<Cmd>silent! %foldclose!<CR>", { desc = "Close all folds" })

return M

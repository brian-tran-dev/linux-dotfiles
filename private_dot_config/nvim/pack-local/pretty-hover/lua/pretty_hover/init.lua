-- pretty_hover: LSP hover from every attached server, doxygen/JSDoc rendered as markdown.
local api = vim.api
local config = require("pretty_hover.config")
local parser = require("pretty_hover.parser")
local number = require("pretty_hover.number")
local float = require("pretty_hover.float")

local M = {}

local range_ns = api.nvim_create_namespace("pretty_hover_range")
local METHOD = "textDocument/hover"

local ok_util, util = pcall(require, "pack_local.util")
local sanitize = ok_util and util.sanitize or function(s)
	return (s:gsub("[%z\1-\8\11-\31\127]", ""))
end

local function define_highlights()
	for name, spec in pairs(config.options.hl) do
		api.nvim_set_hl(0, "PH" .. name, { fg = spec.color, default = true })
	end
end

---@param opts? table
function M.setup(opts)
	config.set(opts)
	define_highlights()
	api.nvim_create_autocmd("ColorScheme", {
		group = api.nvim_create_augroup("pretty_hover_colors", { clear = true }),
		callback = define_highlights,
	})
end

function M.get_config()
	return config.options
end

function M.close()
	float.close()
end

---@param lines string[]
---@param ft string
---@param source_buf integer
---@param hl? table
local function show(lines, ft, source_buf, hl)
	return float.open({
		lines = lines,
		hl = hl,
		ft = ft,
		cfg = config.options,
		source_buf = source_buf,
		on_close = function()
			if api.nvim_buf_is_valid(source_buf) then
				api.nvim_buf_clear_namespace(source_buf, range_ns, 0, -1)
			end
		end,
	})
end

--- Show number formats for the word under the cursor. Returns true if shown.
---@return boolean
function M.show_number()
	if not config.options.number_formats then
		return false
	end
	local lines = number.under_cursor()
	if not lines then
		return false
	end
	show(lines, "markdown", api.nvim_get_current_buf())
	return true
end

--- Highlight the hovered range in the source buffer while the float is open.
local function highlight_range(bufnr, range, encoding)
	local function byte_col(pos)
		local line = api.nvim_buf_get_lines(bufnr, pos.line, pos.line + 1, false)[1] or ""
		return vim.str_byteindex(line, encoding or "utf-16", pos.character, false)
	end
	local s, e = range.start, range["end"]
	pcall(vim.hl.range, bufnr, range_ns, "LspReferenceTarget", { s.line, byte_col(s) }, { e.line, byte_col(e) }, {
		priority = vim.hl.priorities.user,
	})
end

--- Merge hover results from several clients (same layout as Neovim's built-in hover).
---@param results table<integer, lsp.Hover>
---@param bufnr integer
---@return string[] lines, string format
local function merge(results, bufnr)
	local ids = vim.tbl_keys(results)
	table.sort(ids)
	local contents, format = {}, "markdown"
	for _, id in ipairs(ids) do
		local result = results[id]
		local client = vim.lsp.get_client_by_id(id)
		if #ids > 1 then
			contents[#contents + 1] = "# " .. (client and client.name or ("client " .. id))
		end
		local c = result.contents
		if type(c) == "table" and c.kind == "plaintext" then
			local plain = vim.split(c.value or "", "\n", { trimempty = true })
			if #ids == 1 then
				format = "text"
				contents = plain
			else
				contents[#contents + 1] = "```"
				vim.list_extend(contents, plain)
				contents[#contents + 1] = "```"
			end
		else
			vim.list_extend(contents, vim.lsp.util.convert_input_to_markdown_lines(c))
		end
		if result.range then
			highlight_range(bufnr, result.range, client and client.offset_encoding)
		end
		contents[#contents + 1] = "---"
	end
	contents[#contents] = nil
	return contents, format
end

---@param results table<integer, { err?: table, result?: lsp.Hover }>
---@param bufnr integer
local function on_results(results, bufnr)
	if api.nvim_get_current_buf() ~= bufnr then
		return -- buffer changed while waiting for slow servers
	end
	local ok_results = {}
	for id, resp in pairs(results) do
		if resp.err then
			vim.lsp.log.error(resp.err.code, resp.err.message)
		elseif resp.result and resp.result.contents then
			ok_results[id] = resp.result
		end
	end
	if vim.tbl_isempty(ok_results) then
		if not M.show_number() then
			vim.notify("No information available", vim.log.levels.INFO)
		end
		return
	end

	api.nvim_buf_clear_namespace(bufnr, range_ns, 0, -1)
	local lines, format = merge(ok_results, bufnr)
	for i, l in ipairs(lines) do
		lines[i] = sanitize(l)
	end

	if format == "text" then
		show(lines, "text", bufnr)
		return
	end

	local source_ft = vim.bo[bufnr].filetype
	local out = parser.convert(lines, config.options, source_ft)
	if #out.lines == 0 then
		if not M.show_number() then
			vim.notify("No information available", vim.log.levels.INFO)
		end
		return
	end
	show(out.lines, out.one_liner and source_ft or "markdown", bufnr, out.hl)
end

--- Request hover from every attached client that supports it and show the merged result.
function M.hover()
	local bufnr = api.nvim_get_current_buf()
	local win = api.nvim_get_current_win()
	local clients = vim.lsp.get_clients({ bufnr = bufnr, method = METHOD })
	if #clients == 0 then
		if not M.show_number() then
			vim.notify(
				"There is no client for this filetype or the client does not support the hover capability.",
				vim.log.levels.WARN
			)
		end
		return
	end
	if not config.options.multi_server then
		clients = { clients[1] }
	end

	local pending, results = #clients, {}
	local function done()
		pending = pending - 1
		if pending == 0 then
			on_results(results, bufnr)
		end
	end
	for _, client in ipairs(clients) do
		local params = vim.lsp.util.make_position_params(win, client.offset_encoding)
		local sent = client:request(METHOD, params, function(err, result)
			results[client.id] = { err = err, result = result }
			done()
		end, bufnr)
		if not sent then
			done()
		end
	end
end

-- Exposed for tests.
M._on_results = on_results

return M

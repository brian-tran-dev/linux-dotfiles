-- pretty_hover: LSP hover from every attached server, doxygen/JSDoc rendered as markdown.
local api = vim.api
local config = require("pretty_hover.config")
local parser = require("pretty_hover.parser")
local number = require("pretty_hover.number")
local float = require("pretty_hover.float")

local M = {}

local range_ns = api.nvim_create_namespace("pretty_hover_range")
local request_group = api.nvim_create_augroup("pretty_hover_request", { clear = true })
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

---@class PrettyHoverRequest
---@field buf integer        source buffer
---@field win integer        source window
---@field cursor integer[]   cursor ({1-based row, 0-based col}) when the hover was requested
---@field tick integer       b:changedtick when the hover was requested
---@field clients table<integer, vim.lsp.Client>  client id -> client
---@field waiting table<integer, integer|false>   unanswered requests: client id -> request id (false until known)
---@field results table<integer, { err?: lsp.ResponseError, result?: lsp.Hover }>
---@field timer? uv.uv_timer_t  deadline timer, started by the first non-empty reply
---@field sending boolean    requests are still being sent
---@field done boolean       finished or cancelled; replies arriving later are ignored

--- The hover request in flight (at most one).
---@type PrettyHoverRequest|nil
local active

--- Cancel one request if the client still has it pending (its reply may already be
--- on the way, in which case cancelling would only log an error).
---@param client vim.lsp.Client
---@param id integer|false|nil
local function cancel_request(client, id)
	local pending = id and client.requests[id]
	if pending and pending.type == "pending" then
		client:cancel_request(id)
	end
end

--- End a request: later replies are ignored, the deadline timer is stopped and every
--- request that has not been answered yet is cancelled.
---@param req PrettyHoverRequest
local function stop(req)
	if req.done then
		return
	end
	req.done = true
	if active == req then
		active = nil
		api.nvim_clear_autocmds({ group = request_group })
	end
	if req.timer then
		req.timer:stop()
		if not req.timer:is_closing() then
			req.timer:close()
		end
		req.timer = nil
	end
	for client_id, id in pairs(req.waiting) do
		cancel_request(req.clients[client_id], id)
	end
	req.waiting = {}
end

--- Cancel the hover request in flight, if any.
function M.cancel()
	if active then
		stop(active)
	end
end

--- Close the hover float and cancel a request still in flight.
function M.close()
	M.cancel()
	float.close()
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

---@alias PrettyHoverRange { range: lsp.Range, encoding?: string }

---@param lines string[]
---@param ft string
---@param source_buf integer
---@param hl? table
---@param ranges? PrettyHoverRange[] hovered ranges to highlight in the source buffer
local function show(lines, ft, source_buf, hl, ranges)
	local buf, win = float.open({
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
	-- Only now that the float is open: float.open() closes the previous float (which
	-- clears its range), and this float's on_close clears these ranges. A highlight
	-- set without a float would never be cleared.
	if ranges and #ranges > 0 then
		api.nvim_buf_clear_namespace(source_buf, range_ns, 0, -1)
		for _, r in ipairs(ranges) do
			highlight_range(source_buf, r.range, r.encoding)
		end
	end
	return buf, win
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

local function no_information()
	if not M.show_number() then
		vim.notify("No information available", vim.log.levels.INFO)
	end
end

--- True if hover contents have visible text (MarkupContent, MarkedString or a list of them).
---@param c any
---@return boolean
local function has_content(c)
	if type(c) == "string" then
		return c:find("%S") ~= nil
	elseif type(c) ~= "table" then
		return false
	elseif c.value ~= nil then
		return type(c.value) == "string" and c.value:find("%S") ~= nil
	end
	for _, item in ipairs(c) do
		if has_content(item) then
			return true
		end
	end
	return false
end

--- Merge hover results from several clients (same layout as Neovim's built-in hover).
---@param results table<integer, lsp.Hover>
---@return string[] lines, string format, PrettyHoverRange[] ranges
local function merge(results)
	local ids = vim.tbl_keys(results)
	table.sort(ids)
	local contents, format, ranges = {}, "markdown", {}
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
			ranges[#ranges + 1] = { range = result.range, encoding = client and client.offset_encoding }
		end
		contents[#contents + 1] = "---"
	end
	contents[#contents] = nil
	return contents, format, ranges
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
		elseif resp.result and has_content(resp.result.contents) then
			ok_results[id] = resp.result
		end
	end
	if vim.tbl_isempty(ok_results) then
		no_information()
		return
	end

	local lines, format, ranges = merge(ok_results)
	for i, l in ipairs(lines) do
		lines[i] = sanitize(l)
	end

	if format == "text" then
		show(lines, "text", bufnr, nil, ranges)
		return
	end

	local source_ft = vim.bo[bufnr].filetype
	local out = parser.convert(lines, config.options, source_ft)
	local blank = true
	for _, l in ipairs(out.lines) do
		if l:find("%S") then
			blank = false
			break
		end
	end
	if blank then
		no_information() -- e.g. only an empty code fence
		return
	end
	show(out.lines, out.one_liner and source_ft or "markdown", bufnr, out.hl, ranges)
end

--- True if the current window, its buffer, the cursor position and the buffer
--- contents are still what they were when the hover was requested.
---@param req PrettyHoverRequest
---@return boolean
local function unchanged(req)
	if api.nvim_get_current_win() ~= req.win or not api.nvim_buf_is_valid(req.buf) then
		return false
	end
	if api.nvim_win_get_buf(req.win) ~= req.buf or api.nvim_buf_get_changedtick(req.buf) ~= req.tick then
		return false
	end
	local cur = api.nvim_win_get_cursor(req.win)
	return cur[1] == req.cursor[1] and cur[2] == req.cursor[2]
end

---@param req PrettyHoverRequest
local function finish(req)
	if req.done then
		return
	end
	stop(req) -- cancels the requests still unanswered
	if not unchanged(req) then
		return -- stale answer
	end
	-- The float takes focus: never open it while a command line, a prompt or an
	-- operator (waiting for its motion) is pending.
	local mode = api.nvim_get_mode().mode
	if mode:find("^[cr]") or mode:find("^no") then
		return
	end
	on_results(req.results, req.buf)
end

---@param req PrettyHoverRequest
---@param client_id integer
---@param err? lsp.ResponseError
---@param result? lsp.Hover
local function on_reply(req, client_id, err, result)
	if req.done or req.waiting[client_id] == nil then
		return -- late reply: deadline passed, cancelled or superseded
	end
	req.waiting[client_id] = nil
	req.results[client_id] = { err = err, result = result }
	if not req.sending and next(req.waiting) == nil then
		finish(req) -- every server has answered
		return
	end
	local deadline = config.options.deadline_ms
	if not req.timer and type(deadline) == "number" and not err and result and has_content(result.contents) then
		-- First useful answer: give the other servers `deadline_ms` more.
		local timer = assert(vim.uv.new_timer())
		req.timer = timer
		timer:start(
			math.max(0, deadline),
			0,
			vim.schedule_wrap(function()
				finish(req)
			end)
		)
	end
end

--- Request hover from every attached client that supports it and show the merged result.
function M.hover()
	M.cancel() -- a new hover replaces the one in flight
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

	---@type PrettyHoverRequest
	local req = {
		buf = bufnr,
		win = win,
		cursor = api.nvim_win_get_cursor(win),
		tick = api.nvim_buf_get_changedtick(bufnr),
		clients = {},
		waiting = {},
		results = {},
		sending = true,
		done = false,
	}
	active = req

	-- Anything that would make the answer stale cancels the request right away;
	-- finish() re-checks window, buffer, cursor and changedtick in any case.
	api.nvim_create_autocmd({ "CursorMoved", "InsertEnter", "TextChanged", "BufLeave", "WinLeave" }, {
		group = request_group,
		buffer = bufnr,
		callback = function(ev)
			if (ev.event == "CursorMoved" or ev.event == "TextChanged") and unchanged(req) then
				return -- reported late for a move or change made before the request
			end
			stop(req)
		end,
	})

	for _, client in ipairs(clients) do
		local cid = client.id
		req.clients[cid] = client
		req.waiting[cid] = false
		local params = vim.lsp.util.make_position_params(win, client.offset_encoding)
		local sent, id = client:request(METHOD, params, function(err, result)
			on_reply(req, cid, err, result)
		end, bufnr)
		if req.done then
			-- Cancelled while sending (LspRequest autocmds run inside client:request).
			if sent then
				cancel_request(client, id)
			end
			return
		end
		if not sent then
			on_reply(req, cid, nil, nil) -- client is shutting down: counts as an empty reply
		elseif req.waiting[cid] == false then
			req.waiting[cid] = id or nil -- not answered synchronously: remember the id
		end
	end
	req.sending = false
	if next(req.waiting) == nil then
		finish(req)
	end
end

-- Exposed for tests.
M._on_results = on_results

return M

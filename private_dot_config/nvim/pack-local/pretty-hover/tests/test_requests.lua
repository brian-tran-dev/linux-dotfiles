-- Run: nvim --clean --headless -l pack-local/pretty-hover/tests/test_requests.lua
-- Request handling with fake in-process LSP servers: deadline, cancelling, stale results.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(vim.fn.fnamemodify(root, ":h") .. "/core")

local api = vim.api
local ph = require("pretty_hover")
local float = require("pretty_hover.float")
ph.setup({ max_height = 10, border = "rounded", wrap = true })

-- Keep the user's lsp.log untouched, but record what Neovim would have logged as errors.
vim.lsp.log.set_level(vim.log.levels.OFF)
local log_errors = {}
local lsp_log = require("vim.lsp.log")
lsp_log.error = function(...)
	log_errors[#log_errors + 1] = table.concat(vim.tbl_map(tostring, { ... }), " ")
end
local notifications = {}
vim.notify = function(msg)
	notifications[#notifications + 1] = msg
end

local failures = 0
local function check(name, cond, info)
	if cond then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. (info ~= nil and ("  " .. vim.inspect(info)) or ""))
	end
end

local METHOD = "textDocument/hover"
local range_ns = api.nvim_get_namespaces()["pretty_hover_range"]

--- Fake in-process server.
--- opts.delay: reply after this many ms (nil = never answers)
--- opts.reply(n): hover result for the n-th hover request
--- opts.ignore_cancel: keep replying after $/cancelRequest (like a server that ignores it)
local function fake(opts)
	local log = { requests = {}, cancels = {} }
	local function cmd(dispatchers)
		local closing, next_id = false, 0
		local pending = {} ---@type table<integer, { timer: uv.uv_timer_t, notify_reply?: function }>
		local srv = {}
		function srv.request(method, _, callback, notify_reply)
			next_id = next_id + 1
			local id = next_id
			local function respond(result)
				if notify_reply then
					notify_reply(id)
				end
				callback(nil, result, id)
			end
			if method == "initialize" then
				respond({ capabilities = { hoverProvider = true } })
			elseif method == METHOD then
				log.requests[#log.requests + 1] = id
				local n = #log.requests
				if opts.delay then
					local timer = assert(vim.uv.new_timer())
					pending[id] = { timer = timer, notify_reply = notify_reply }
					timer:start(
						opts.delay,
						0,
						vim.schedule_wrap(function()
							timer:close()
							pending[id] = nil
							respond(opts.reply(n))
						end)
					)
				end
			else
				respond(vim.NIL)
			end
			return true, id
		end
		function srv.notify(method, params)
			if method == "$/cancelRequest" then
				log.cancels[#log.cancels + 1] = params.id
				local p = pending[params.id]
				if p and not opts.ignore_cancel then
					-- Like a real server answering RequestCancelled: the request completes,
					-- the handler is never called.
					p.timer:stop()
					p.timer:close()
					pending[params.id] = nil
					if p.notify_reply then
						p.notify_reply(params.id)
					end
				end
			elseif method == "exit" then
				closing = true
				dispatchers.on_exit(0, 0)
			end
			return true
		end
		function srv.is_closing()
			return closing
		end
		function srv.terminate()
			closing = true
		end
		return srv
	end
	return cmd, log
end

local function markdown(text, range)
	return function()
		return { contents = { kind = "markdown", value = text }, range = range }
	end
end

local scenario_count = 0
--- New buffer in the current window with the given fake servers attached.
--- Returns the buffer and the servers' logs (same order as `servers`).
local function scenario(servers)
	ph.close()
	scenario_count = scenario_count + 1
	local buf = api.nvim_create_buf(true, false)
	api.nvim_set_current_buf(buf)
	api.nvim_buf_set_lines(buf, 0, -1, false, { "local value = compute(1)", "print(value)", "plain words here" })
	api.nvim_win_set_cursor(0, { 1, 15 })
	local logs = {}
	for i, opts in ipairs(servers) do
		local cmd, log = fake(opts)
		logs[i] = log
		vim.lsp.start({ name = ("fake-%d-%d"):format(scenario_count, i), cmd = cmd, root_dir = root }, { bufnr = buf })
	end
	vim.wait(1000, function()
		return #vim.lsp.get_clients({ bufnr = buf, method = METHOD }) == #servers
	end, 5)
	return buf, logs
end

local function float_lines()
	return float.is_open() and api.nvim_buf_get_lines(float.buf, 0, -1, false) or {}
end

local function has_line(lines, text)
	for _, l in ipairs(lines) do
		if l:find(text, 1, true) then
			return true
		end
	end
	return false
end

--- Call hover() and wait for the float; returns the elapsed ms (nil if no float).
local function hover_and_wait(timeout)
	local t0 = vim.uv.hrtime()
	ph.hover()
	if vim.wait(timeout or 2000, float.is_open, 1) then
		return (vim.uv.hrtime() - t0) / 1e6
	end
end

-- 1. Deadline: fast (10 ms), slow (800 ms, ignores cancel) and silent servers.
do
	local src, logs = scenario({
		{
			delay = 10,
			reply = markdown(
				"fast docs",
				{ start = { line = 0, character = 14 }, ["end"] = { line = 0, character = 21 } }
			),
		},
		{ delay = 800, reply = markdown("slow docs"), ignore_cancel = true },
		{ delay = nil },
	})
	check("deadline: 3 clients attached", #vim.lsp.get_clients({ bufnr = src, method = METHOD }) == 3)
	local ms = hover_and_wait()
	check("deadline: float opened", ms ~= nil)
	-- (libuv timers start from the loop's cached clock, so allow some early firing)
	check("deadline: opened ~300 ms after the first reply", ms and ms >= 250 and ms < 550, ms)
	local lines = float_lines()
	check("deadline: fast server content", has_line(lines, "fast docs"), lines)
	check("deadline: single section, no client header", lines[1] == "fast docs", lines)
	check("deadline: slow request cancelled", vim.deep_equal(logs[2].cancels, logs[2].requests), logs[2])
	check("deadline: silent request cancelled", vim.deep_equal(logs[3].cancels, logs[3].requests), logs[3])
	check("deadline: fast request not cancelled", #logs[1].cancels == 0, logs[1])
	local marks = api.nvim_buf_get_extmarks(src, range_ns, 0, -1, {})
	check("deadline: hovered range highlighted with the float", #marks == 1, #marks)
	local fbuf = float.buf
	vim.wait(700) -- the slow server answers at 800 ms anyway
	check("deadline: late reply ignored (same float)", float.is_open() and float.buf == fbuf)
	check("deadline: late reply not shown", not has_line(float_lines(), "slow docs"))
	ph.close()
	marks = api.nvim_buf_get_extmarks(src, range_ns, 0, -1, {})
	check("deadline: range cleared on close", #marks == 0, #marks)
end

-- 2. Every server answers before the deadline: shown as soon as the last one replies.
do
	local _, logs = scenario({
		{ delay = 10, reply = markdown("alpha docs") },
		{ delay = 60, reply = markdown("beta docs") },
	})
	local ms = hover_and_wait()
	check("all replies: shown when the last arrives", ms and ms >= 40 and ms < 250, ms)
	local lines = float_lines()
	check("all replies: merged with headers", lines[1] and lines[1]:find("^# fake%-") ~= nil, lines)
	check("all replies: both contents", has_line(lines, "alpha docs") and has_line(lines, "beta docs"), lines)
	check("all replies: nothing cancelled", #logs[1].cancels == 0 and #logs[2].cancels == 0)
end

-- 3. An empty fast reply does not start the deadline.
do
	scenario({
		{ delay = 10, reply = markdown("") },
		{ delay = 600, reply = markdown("beta docs") },
	})
	local ms = hover_and_wait()
	check("empty reply: waits for real content", ms and ms >= 500, ms)
	local lines = float_lines()
	check("empty reply: empty section dropped", lines[1] == "beta docs", lines)
end

-- 4. deadline_ms = false waits for every server.
do
	ph.setup({ max_height = 10, border = "rounded", wrap = true, deadline_ms = false })
	scenario({
		{ delay = 10, reply = markdown("alpha docs") },
		{ delay = 600, reply = markdown("beta docs") },
	})
	local ms = hover_and_wait()
	check("deadline off: waits for all", ms and ms >= 500, ms)
	check("deadline off: both contents", has_line(float_lines(), "beta docs"))
	ph.setup({ max_height = 10, border = "rounded", wrap = true })
end

-- 5. A second hover cancels the first; the older answer is never shown.
do
	local _, logs = scenario({
		{
			delay = 200,
			ignore_cancel = true,
			reply = function(n)
				return { contents = { kind = "markdown", value = "answer " .. n } }
			end,
		},
	})
	ph.hover()
	vim.wait(50)
	local ms = hover_and_wait()
	check("second hover: float opened", ms ~= nil)
	check("second hover: first request cancelled", logs[1].cancels[1] == logs[1].requests[1], logs[1])
	local lines = float_lines()
	check("second hover: shows the newer answer", lines[1] == "answer 2", lines)
end

-- 6. Cursor moved before the reply (CursorMoved fires): cancelled, nothing shown.
do
	local src, logs = scenario({ { delay = 100, reply = markdown("docs") } })
	ph.hover()
	api.nvim_win_set_cursor(0, { 2, 0 })
	api.nvim_exec_autocmds("CursorMoved", { buffer = src })
	check("cursor moved: request cancelled", #logs[1].cancels == 1, logs[1])
	vim.wait(250)
	check("cursor moved: nothing shown", not float.is_open())
end

-- 7. Cursor moved without CursorMoved firing: the result is dropped on arrival.
do
	scenario({ { delay = 100, reply = markdown("docs") } })
	ph.hover()
	api.nvim_win_set_cursor(0, { 2, 0 })
	vim.wait(250)
	check("cursor moved silently: nothing shown", not float.is_open())
end

-- 8. A late CursorMoved for a move made before the request does not cancel it.
do
	local src, logs = scenario({ { delay = 50, reply = markdown("docs") } })
	ph.hover()
	api.nvim_exec_autocmds("CursorMoved", { buffer = src })
	api.nvim_exec_autocmds("TextChanged", { buffer = src })
	local opened = vim.wait(500, float.is_open, 5)
	check("spurious CursorMoved/TextChanged: still shown", opened and #logs[1].cancels == 0, logs[1])
end

-- 9. Buffer edited while waiting (changedtick differs): dropped.
do
	local src = scenario({ { delay = 100, reply = markdown("docs") } })
	ph.hover()
	api.nvim_buf_set_lines(src, 2, 3, false, { "edited" })
	vim.wait(250)
	check("buffer edited: nothing shown", not float.is_open())
end

-- 10. InsertEnter / BufLeave / WinLeave cancel the request.
for _, event in ipairs({ "InsertEnter", "BufLeave", "WinLeave" }) do
	local src, logs = scenario({ { delay = nil } })
	ph.hover()
	api.nvim_exec_autocmds(event, { buffer = src })
	check(event .. ": request cancelled", #logs[1].cancels == 1, logs[1])
end

-- 11. Another window became current (no WinLeave fired): result dropped.
-- (The command-line/prompt/operator-pending check in finish() needs a real UI; not tested here.)
do
	local _, logs = scenario({ { delay = 100, reply = markdown("docs") } })
	ph.hover()
	vim.cmd("noautocmd split")
	vim.wait(250)
	check("window changed silently: request answered", #logs[1].cancels == 0, logs[1])
	check("window changed silently: nothing shown", not float.is_open())
	vim.cmd("close")
end

-- 12. Range highlight is never left behind when no float opens.
do
	local src = scenario({})
	notifications = {}
	api.nvim_win_set_cursor(0, { 3, 0 }) -- "plain": not a number, so no number-format float
	local range = { start = { line = 2, character = 0 }, ["end"] = { line = 2, character = 5 } }
	ph._on_results({ [1] = { result = { contents = { kind = "markdown", value = "  \n" }, range = range } } }, src)
	check("empty result: no float", not float.is_open())
	check("empty result: no range left behind", #api.nvim_buf_get_extmarks(src, range_ns, 0, -1, {}) == 0)
	check("empty result: notified", notifications[#notifications] == "No information available", notifications)
	ph._on_results(
		{ [1] = { result = { contents = { kind = "markdown", value = "```text\n```" }, range = range } } },
		src
	)
	check("blank converted result: no float", not float.is_open())
	check("blank converted result: no range left behind", #api.nvim_buf_get_extmarks(src, range_ns, 0, -1, {}) == 0)
	-- A real result highlights the range only together with its float.
	ph._on_results({ [1] = { result = { contents = { kind = "markdown", value = "docs" }, range = range } } }, src)
	check(
		"result with float: range highlighted",
		float.is_open() and #api.nvim_buf_get_extmarks(src, range_ns, 0, -1, {}) == 1
	)
	ph.close()
	check("result with float: range cleared on close", #api.nvim_buf_get_extmarks(src, range_ns, 0, -1, {}) == 0)
end

check("no LSP errors logged (e.g. cancelling finished requests)", #log_errors == 0, log_errors)

for _, client in ipairs(vim.lsp.get_clients()) do
	client:stop(true)
end
if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all request tests passed")
os.exit(0)

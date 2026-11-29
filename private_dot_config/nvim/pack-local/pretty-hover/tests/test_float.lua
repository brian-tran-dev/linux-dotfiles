-- Run: nvim --clean --headless -l pack-local/pretty-hover/tests/test_float.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(vim.fn.fnamemodify(root, ":h") .. "/core")

local api = vim.api
local ph = require("pretty_hover")
ph.setup({ max_height = 10, border = "rounded", wrap = true })

local failures = 0
local function check(name, cond, info)
	if cond then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. (info and ("  " .. vim.inspect(info)) or ""))
	end
end

-- Source buffer with some text.
local src = api.nvim_get_current_buf()
api.nvim_buf_set_lines(src, 0, -1, false, { "local value = compute(1)", "print(255)" })
api.nvim_win_set_cursor(0, { 1, 15 })
local src_win = api.nvim_get_current_win()

-- Fake responses from two "clients" (ids that don't exist -> named "client N").
local long = {}
for i = 1, 30 do
	long[#long + 1] = "line " .. i
end
ph._on_results({
	[1] = {
		result = {
			contents = {
				kind = "markdown",
				value = "@brief Computes \27[31mstuff\27[0m.\n@param x input\n@note careful\n" .. table.concat(long, "\n"),
			},
			range = { start = { line = 0, character = 14 }, ["end"] = { line = 0, character = 21 } },
		},
	},
	[2] = { result = { contents = { kind = "plaintext", value = "plain text from server two" } } },
}, src)

local float = require("pretty_hover.float")
check("float opened", float.is_open())
local win = float.win
check("float focused", api.nvim_get_current_win() == win)
local wcfg = api.nvim_win_get_config(win)
check("relative to cursor", wcfg.relative == "win" or wcfg.relative == "cursor", wcfg.relative)
check("max height 10", wcfg.height == 10, wcfg.height)
check("wrap on", vim.wo[win].wrap)
local lines = api.nvim_buf_get_lines(float.buf, 0, -1, false)
check("client headers", lines[1] == "# client 1", lines[1])
check("escape sequences stripped", lines[2] == "**Computes stuff.**", lines[2])
local joined = table.concat(lines, "\n")
check("merged second client", joined:find("plain text from server two", 1, true) ~= nil)
check("params group", joined:find("**Parameters**", 1, true) ~= nil)
local marks = api.nvim_buf_get_extmarks(float.buf, -1, 0, -1, { details = true })
local has_note = false
for _, m in ipairs(marks) do
	if m[4].hl_group == "PHinfo" then
		has_note = true
	end
end
check("note highlight", has_note)
local range_marks = api.nvim_buf_get_extmarks(src, api.nvim_get_namespaces()["pretty_hover_range"], 0, -1, {})
check("source range highlighted", #range_marks == 1, #range_marks)

-- q closes, focus returns, range highlight cleared.
api.nvim_feedkeys("q", "x", false)
check("closed with q", not float.is_open())
check("focus back to source", api.nvim_get_current_win() == src_win)
range_marks = api.nvim_buf_get_extmarks(src, api.nvim_get_namespaces()["pretty_hover_range"], 0, -1, {})
check("range highlight cleared", #range_marks == 0, #range_marks)

-- <Esc> and <C-c> close as well.
for _, key in ipairs({ "<Esc>", "<C-c>" }) do
	ph._on_results({ [1] = { result = { contents = { kind = "markdown", value = "hello\nworld" } } } }, src)
	check("reopened for " .. key, float.is_open())
	api.nvim_feedkeys(api.nvim_replace_termcodes(key, true, false, true), "x", false)
	check("closed with " .. key, not float.is_open())
end

-- No results -> number formats for the number under the cursor.
api.nvim_win_set_cursor(0, { 2, 7 })
ph._on_results({}, src)
check("number float opened", float.is_open())
lines = api.nvim_buf_get_lines(float.buf, 0, -1, false)
check("number hex line", lines[6] == "Hexadecimal: 0xFF", lines)
ph.close()

-- Going back to the source window and moving closes the float.
ph._on_results({ [1] = { result = { contents = { kind = "markdown", value = "a\nb" } } } }, src)
api.nvim_set_current_win(src_win)
api.nvim_win_set_cursor(src_win, { 1, 0 })
api.nvim_exec_autocmds("CursorMoved", { buffer = src })
check("closed on source cursor move", not float.is_open())

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all float tests passed")

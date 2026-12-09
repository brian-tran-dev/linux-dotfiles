-- <leader>fg: search both sides of the files in the tree:
-- nvim --clean --headless -l pack-local/diff-view/tests/test_search.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
local search = require("diff_view.search")

local function texts(matches, rows)
	return vim.tbl_map(function(m)
		return ({ [0] = " ", "-", "+" })[m.side] .. rows.lines[m.row]
	end, matches)
end

H.test("pattern: smart case, literal or regex", function()
	H.check("lowercase ignores case", search.ignore_case("needle", true))
	H.check("an uppercase letter matches case", not search.ignore_case("Needle", true))
	H.check("escapes do not count in regex mode", search.ignore_case("foo\\S+", true) and not search.ignore_case("foo\\S+", false))
	H.check("literal: very nomagic, backslashes doubled", search.pattern("a\\b(", false) == "\\c\\Va\\\\b(")
	H.check("regex: very magic", search.pattern("x+", true) == "\\c\\vx+")
	H.check("ripgrep literals stay literal", search.translate("a = <b> & ~ @ %") == "a \\= \\<b\\> \\& \\~ \\@ \\%")
	H.check("non-capturing group and lazy quantifiers", search.translate("(?:a|b)+? x*? y??") == "%(a|b){-1,} x{-} y{-0,1}")
	H.check("character classes copied", search.translate("[]=<]x[^=]") == "[]=<]x[^=]")
	H.check("word boundary", search.translate("\\bfoo\\b") == "%(<|>)foo%(<|>)")
	local L = { "x a = b", "<div> & ~ @ %", "foobar", "fn() {" }
	local function hits(q, regex)
		return vim.tbl_map(function(m)
			return m.idx .. ":" .. m.text
		end, vim.fn.matchstrlist(L, search.pattern(q, regex)))
	end
	H.check("= literal", vim.deep_equal(hits("a = b", true), { "0:a = b" }))
	H.check("<div> literal", vim.deep_equal(hits("<div>", true), { "1:<div>" }))
	H.check("alternation", vim.deep_equal(hits("bar|div", true), { "1:div", "2:bar" }))
	H.check("\\b is a boundary", #hits("\\bbar", true) == 0 and #hits("\\bfoo", true) == 1)
	H.check("literal mode takes ( as text", vim.deep_equal(hits("fn() {", false), { "3:fn() {" }))
end)

H.test("rows and find: each line once, sides kept", function()
	local rows = search.rows({ "a", "old needle", "c" }, { "a", "new needle", "c", "needle end", "Needle" }, { { 2, 1, 2, 1 }, { 4, 0, 4, 2 } })
	H.check("composite order", vim.deep_equal(rows.lines, { "a", "old needle", "new needle", "c", "needle end", "Needle" }), rows.lines)
	local m = search.find({ { rows = rows } }, search.pattern("needle", true), 100)
	H.check("deleted, added, unchanged-free order", vim.deep_equal(texts(m, rows), { "-old needle", "+new needle", "+needle end", "+Needle" }), texts(m, rows))
	H.check("old line number for a deleted line", m[1].lnum == 2 and m[1].side == 1)
	H.check("new line number for an added line", m[3].lnum == 4 and m[3].side == 2)
	H.check("byte column and positions", m[1].col == 4 and vim.deep_equal(m[1].positions, { 5, 6, 7, 8, 9, 10 }), m[1])
	local cs = search.find({ { rows = rows } }, search.pattern("Needle", true), 100)
	H.check("smart case", #cs == 1 and cs[1].lnum == 5)
	local two = search.find({ { rows = rows } }, search.pattern("e", true), 2)
	local _, _, capped = search.find({ { rows = rows } }, search.pattern("e", true), 2)
	H.check("capped", #two == 2 and capped == true)
	local multi = search.find({ { rows = rows } }, search.pattern("e", true), 100)
	H.check("one entry per line, every match highlighted", #multi[1].positions == #("old needle"):gsub("[^e]", ""), multi[1])
	local bad, err = search.find({ { rows = rows } }, search.pattern("needle(", true), 100)
	H.check("invalid pattern: error", bad == nil and err ~= nil)
end)

-- end to end -------------------------------------------------------------------------

vim.o.columns, vim.o.lines = 140, 40
vim.o.hidden = true
vim.g.mapleader = " "
require("diff_view").setup({ preview_debounce_ms = 10, refresh_debounce_ms = 20, edit_debounce_ms = 20 })
local session = require("diff_view.session")
local keys = require("diff_view.keys")

local repo = H.new_repo()
H.write(repo, "src/app.lua", "local needle_keep = 0\nlocal needle_old = 2\nreturn a\n")
H.write(repo, "gone.txt", "needle in a deleted file\n")
H.write(repo, "bin.dat", "a\0b")
H.write(repo, "plain.txt", "nothing\n")
H.commit(repo, "init", "Alice", 1700000000)
H.write(repo, "src/app.lua", "local needle_keep = 0\nlocal needle_new = 3\nreturn a\n-- Needle tail\n")
os.remove(repo .. "/gone.txt")
H.write(repo, "bin.dat", "a\0c")
H.write(repo, "fresh.txt", "a needle here\n")
vim.cmd.cd(repo)

local function rt()
	local _, r = session._state()
	return r
end

local captured
local function stub_snacks()
	local hl = {
		offset = function(ret)
			local n = 0
			for _, r in ipairs(ret) do
				n = n + #(r[1] or "")
			end
			return n
		end,
		matches = function(ret, positions, offset)
			for _, p in ipairs(positions) do
				ret[#ret + 1] = { col = p - 1 + offset, end_col = p + offset, hl_group = "SnacksPickerMatch" }
			end
			return ret
		end,
		format = function(_, text, ret)
			ret[#ret + 1] = { text }
		end,
	}
	package.loaded.snacks = {
		picker = {
			pick = function(o)
				captured = o
			end,
			highlight = hl,
			format = {
				filename = function(item)
					return { { item.file .. ":" .. item.pos[1] } }
				end,
			},
		},
	}
end

local function find(q, regex)
	return captured.finder({ regex = regex }, { filter = { search = q } })
end

local function summary(items)
	return vim.tbl_map(function(it)
		return ({ [0] = " ", "-", "+" })[it.dv_side] .. it.file .. ":" .. it.pos[1]
	end, items)
end

-- a new view each time, even for the file already shown
local function open_item(item)
	local before = rt().view
	captured.confirm({ close = function() end }, item)
	return H.wait(3000, function()
		local r = rt()
		return r and r.view ~= nil and r.view ~= before and r.entry ~= nil and r.entry.path == item.dv_match.path
	end)
end

H.test("<leader>fg: mapped, picker over both sides", function()
	vim.cmd("DiffCommit")
	H.check("session", H.wait(3000, function()
		return rt() and rt().view ~= nil
	end))
	H.check("mapped on the tree and the diff pane", keys.has(rt().tv.buf, "n", "<leader>fg") and keys.has(rt().view:buffers()[1], "n", "<leader>fg"))
	stub_snacks()
	session.grep()
	H.check("picker opened", H.wait(3000, function()
		return captured ~= nil
	end))
	H.check("live, regex by default", captured.live == true and captured.regex == true)
	H.check("title counts files, binary skipped", captured.title == "Grep 3 changed files (1 skipped)", captured.title)
	H.check("empty search: nothing", #find("", true) == 0)
	local items = find("needle", true)
	H.check(
		"added, deleted and unchanged lines, deleted files, new files",
		vim.deep_equal(summary(items), { " src/app.lua:1", "-src/app.lua:2", "+src/app.lua:2", "+src/app.lua:4", "+fresh.txt:1", "-gone.txt:1" }),
		summary(items)
	)
	H.check("in tree order (folders first), then row order", items[1].file == "src/app.lua")
	H.check("match positions", vim.deep_equal(items[5].positions, { 3, 4, 5, 6, 7, 8 }), items[5].positions)
	H.check("regex", #find("needle_(old|new)", true) == 2)
	H.check("<a-r> off: the same text literally", #find("needle_(old|new)", false) == 0 and #find("needle_old", false) == 1)
	H.check("smart case", #find("Needle", true) == 1)
	H.check("invalid pattern: no results", #find("needle(", true) == 0)
	local row = captured.format(items[2], {})
	H.check("format: deleted mark first", row[1][1] == "−" and row[1][2] == "DiffViewCountDelete", row)
	H.check("format: match highlighted", vim.tbl_contains(vim.tbl_map(function(r)
		return r.hl_group
	end, row), "SnacksPickerMatch"))
end)

H.test("<leader>fg preview: the file as the single view shows it", function()
	local item = find("needle_old", true)[1]
	local buf = api.nvim_create_buf(false, true)
	local win = api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 60, height = 10 })
	local ns = api.nvim_create_namespace("test_search_preview")
	local title
	local ctx = setmetatable({
		item = item,
		preview = {
			reset = function()
				api.nvim_buf_set_lines(buf, 0, -1, false, {})
			end,
			set_lines = function(_, lines)
				api.nvim_buf_set_lines(buf, 0, -1, false, lines)
			end,
			highlight = function() end,
			ns = function()
				return ns
			end,
			wo = function() end,
			set_title = function(_, t)
				title = t
			end,
		},
	}, {
		__index = function(_, k)
			return ({ buf = buf, win = win })[k]
		end,
	})
	captured.preview(ctx)
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	H.check("old and new lines in place", vim.deep_equal(lines, { "local needle_keep = 0", "local needle_old = 2", "local needle_new = 3", "return a", "-- Needle tail" }), lines)
	local marks = api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
	local groups = {}
	for _, m in ipairs(marks) do
		groups[m[2] .. ":" .. (m[4].line_hl_group or m[4].hl_group)] = true
	end
	H.check("deleted / added rows coloured, match marked", groups["1:DiffViewDelete"] and groups["2:DiffViewAdd"] and groups["1:SnacksPickerSearch"], groups)
	H.check("−/+ signs instead of row numbers", marks[1] and vim.tbl_contains(vim.tbl_map(function(m) return m[4].sign_text end, marks), "− "), vim.tbl_map(function(m) return m[4].sign_text end, marks))
	H.check("cursor on the match", vim.deep_equal(api.nvim_win_get_cursor(win), { 2, 6 }), api.nvim_win_get_cursor(win))
	H.check("title says which side", title == "src/app.lua  ·  deleted, old line 2", title)
	api.nvim_win_close(win, true)
end)

H.test("<leader>fg opens the match: editable single view", function()
	local items = find("needle", true)
	H.check("added line opened", open_item(items[3]))
	local pane = rt().layout:panes()[1]
	H.check("cursor on the added line and column", api.nvim_get_current_win() == pane and vim.deep_equal(api.nvim_win_get_cursor(pane), { 2, 6 }), api.nvim_win_get_cursor(pane))
	H.check("deleted line opened", open_item(items[2]))
	local ov = rt().view.overlay
	H.check("in the deleted-lines overlay on that line", ov ~= nil and api.nvim_get_current_win() == ov.win and vim.deep_equal(api.nvim_win_get_cursor(ov.win), { 1, 6 }), ov and api.nvim_win_get_cursor(ov.win))
	H.check("deleted file opened", open_item(items[6]))
	H.check("cursor on its line", vim.deep_equal(api.nvim_win_get_cursor(rt().layout:panes()[1]), { 1, 0 }))
end)

H.test("<leader>fg: unsaved edits are searched", function()
	local buf = vim.fn.bufnr(repo .. "/src/app.lua")
	api.nvim_buf_set_lines(buf, 2, 3, false, { "return needle_unsaved" })
	captured = nil
	session.grep()
	H.wait(3000, function()
		return captured ~= nil
	end)
	local items = find("needle_unsaved", true)
	H.check("found as an added line", #items == 1 and items[1].dv_side == 2 and items[1].pos[1] == 3, summary(items))
	api.nvim_buf_call(buf, function()
		vim.cmd("silent! undo")
	end)
end)

H.test("<leader>fg opens the match: multiple view", function()
	session.set_view("multiple")
	H.wait(3000, function()
		return #rt().layout:panes() == 2 and rt().view ~= nil
	end)
	captured = nil
	session.grep()
	H.wait(3000, function()
		return captured ~= nil
	end)
	local items = find("needle_old", true)
	H.check("opened", open_item(items[1]))
	local left = rt().layout:panes()[1]
	H.check("old pane focused on the deleted line", api.nvim_get_current_win() == left and vim.deep_equal(api.nvim_win_get_cursor(left), { 2, 6 }), api.nvim_win_get_cursor(left))
	items = find("Needle tail", true)
	H.check("opened again", open_item(items[1]))
	local right = rt().layout:panes()[2]
	H.check("new pane on the added line", vim.deep_equal(api.nvim_win_get_cursor(right), { 4, 3 }), api.nvim_win_get_cursor(right))
	session.set_view("single")
end)

H.test("<leader>fg in a commit comparison (read-only view)", function()
	H.commit(repo, "second", "Bob", 1700001000)
	vim.cmd("DNow")
	H.wait(3000, function()
		return rt().files and #rt().files == 5 and rt().view ~= nil
	end)
	captured = nil
	session.grep()
	H.wait(3000, function()
		return captured ~= nil
	end)
	local items = find("needle_", true)
	H.check("HEAD~1 → HEAD lines", vim.deep_equal(summary(items), { " src/app.lua:1", "-src/app.lua:2", "+src/app.lua:2" }), summary(items))
	H.check("opened", open_item(items[2]))
	local pane = rt().layout:panes()[1]
	H.check("cursor on the deleted row", vim.deep_equal(api.nvim_win_get_cursor(pane), { 2, 6 }) and api.nvim_get_current_line() == "local needle_old = 2", api.nvim_win_get_cursor(pane))
	package.loaded.snacks = nil
end)

H.test("<leader>fg without snacks: input, then select", function()
	local orig_input, orig_select = vim.ui.input, vim.ui.select
	local listed
	vim.ui.input = function(_, cb)
		cb("needle_new")
	end
	vim.ui.select = function(list, o, cb)
		listed = vim.tbl_map(o.format_item, list)
		cb(list[1])
	end
	session.grep()
	H.wait(3000, function()
		return listed ~= nil
	end)
	vim.ui.input, vim.ui.select = orig_input, orig_select
	H.check("one match listed", listed and #listed == 1 and listed[1] == "+ src/app.lua:2: local needle_new = 3", listed)
	H.check("picked: shown", H.wait(3000, function()
		local pane = rt().layout:panes()[1]
		return api.nvim_get_current_win() == pane and api.nvim_get_current_line() == "local needle_new = 3"
	end))
	vim.cmd("DEnd")
end)

H.finish("search")

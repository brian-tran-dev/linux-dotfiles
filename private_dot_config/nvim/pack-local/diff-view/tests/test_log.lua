-- :diffLog history list: --follow across renames, block rendering, branch lines,
-- selection and navigation, restore.
-- nvim --clean --headless -l pack-local/diff-view/tests/test_log.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
local util = require("diff_view.util")
require("diff_view.highlights").setup()

H.test("relative date wording", function()
	local now = 1800000000
	local cases = {
		{ now - 10, "just now" },
		{ now - 60, "1 minute ago" },
		{ now - 150, "2 minutes ago" },
		{ now - 3600, "1 hour ago" },
		{ now - 3 * 3600, "3 hours ago" },
		{ now - 86400, "1 day ago" },
		{ now - 5 * 86400, "5 days ago" },
		{ now - 40 * 86400, "1 month ago" },
		{ now - 400 * 86400, "1 year ago" },
		{ now - 800 * 86400, "2 years ago" },
	}
	for _, c in ipairs(cases) do
		H.check("relative " .. c[2], util.relative_time(c[1], now) == c[2], util.relative_time(c[1], now))
	end
	H.check("date line", util.date_line(now - 7200, now):match("^2 hours ago %(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil)
end)

-- History: a.txt created, edited, renamed to b.txt, edited; a detached commit on top.
local repo = H.new_repo()
H.write(repo, "a.txt", "one\n")
local c1 = H.commit(repo, "create a", "Alice", 1700000000)
H.git(repo, { "branch", "old" }) -- old branch at c1
H.write(repo, "a.txt", "one\ntwo\n")
H.write(repo, "other.txt", "x\n")
local c2 = H.commit(repo, "edit a", "Bob", 1700001000)
H.git(repo, { "mv", "a.txt", "b.txt" })
local c3 = H.commit(repo, "rename", "Alice", 1700002000)
H.write(repo, "other.txt", "y\n")
H.commit(repo, "unrelated", "Carol", 1700002500) -- does not touch b.txt
H.write(repo, "b.txt", "one\ntwo\nthree\n")
local c4 = H.commit(repo, "edit b", "Ev\27[31mil", 1700003000)
H.git(repo, { "checkout", "-q", "-b", "feature" })
H.git(repo, { "checkout", "-q", "--detach" })
H.write(repo, "b.txt", "one\ntwo\nthree\nfour\n")
local c5 = H.commit(repo, "detached", "Dan", 1700004000)
H.git(repo, { "tag", "only-tag" })

local opts = vim.tbl_extend("force", require("diff_view.config").options, { preview_debounce_ms = 20 })

local function fake_branches(results, available)
	package.loaded["diff_view.branches"] = {
		available = function()
			return available
		end,
		index = function(_, hashes, cb)
			local out = {}
			for _, h in ipairs(hashes) do
				out[h] = results[h] or {}
			end
			vim.schedule(function()
				cb(out)
			end)
			return { cancel = function() end }
		end,
		contains = function(_, hash, cb)
			vim.schedule(function()
				cb(results[hash] or {})
			end)
		end,
	}
	package.loaded["diff_view.log"] = nil
	return require("diff_view.log")
end

local function open_log(log, extra)
	vim.cmd("silent! only")
	local buf = util.scratch("history")
	local win = api.nvim_get_current_win()
	util.set_win_buf(win, buf)
	local selected = {}
	local o = vim.tbl_extend("force", {
		root = repo,
		path = "b.txt",
		buf = buf,
		win = win,
		opts = opts,
		on_select = function(c)
			selected[#selected + 1] = c
		end,
	}, extra or {})
	local L = log.open(o)
	H.wait(3000, function()
		return L:is_done()
	end)
	return L, buf, win, selected
end

H.test("history follows the rename, newest first", function()
	local log = fake_branches({}, true)
	local L, buf, _, selected = open_log(log)
	local cs = L:commits()
	H.check("five commits", #cs == 5, #cs)
	H.check("order", cs[1].hash == c5 and cs[2].hash == c4 and cs[3].hash == c3 and cs[4].hash == c2 and cs[5].hash == c1)
	H.check("paths", cs[1].path == "b.txt" and cs[3].path == "b.txt" and cs[3].old_path == "a.txt"
		and cs[4].path == "a.txt" and cs[5].path == "a.txt", vim.tbl_map(function(c)
			return { c.path, c.old_path }
		end, cs))
	H.check("prev links", cs[1].prev == cs[2] and cs[4].prev == cs[5] and cs[5].prev == nil)
	H.check("parents", cs[1].parents[1] == c4 and #cs[5].parents == 0)
	H.check("first commit selected", selected[1] and selected[1].hash == c5)
	H.check("author cleaned", cs[2].author == "Evil" and not cs[2].author:find("\27"), cs[2].author)
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	H.check("block lines", lines[1] == cs[1].short and lines[2] == "  Author: Dan"
		and lines[3]:match("^  Date: .+ ago %(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil, lines)
	H.check("buffer not modifiable", not vim.bo[buf].modifiable)
	H.check("no trailing blank line", lines[#lines] ~= "")
	L:close()
end)

H.test("branch lines: order from the index, (no branch), loading", function()
	local log = fake_branches({ [c4] = { "feature", "main" }, [c1] = { "old", "feature", "main" } }, true)
	local L, buf = open_log(log)
	H.wait(1000, function()
		return L:commits()[1].branches ~= nil
	end)
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	local text = table.concat(lines, "\n")
	H.check("(no branch) for detached commit", lines[4] == "  (no branch)", lines)
	H.check("branches in given order", text:find("  feature\n  main", 1, true) ~= nil)
	H.check("old branch first for c1", text:find("  old\n  feature\n  main$") ~= nil, lines)
	H.check("no loading left", not text:find("loading branches", 1, true))
	-- cursor -> commit mapping after blocks grew
	local starts = L.starts
	H.check("index_at block starts", L:_index_at(starts[2]) == 2 and L:_index_at(starts[3] - 1) == 2)
	L:close()
end)

H.test("fallback: visible commits only, via contains()", function()
	local log = fake_branches({ [c5] = {}, [c4] = { "feature", "main" } }, false)
	local L, buf = open_log(log)
	H.wait(1000, function()
		return L:commits()[2].branches ~= nil
	end)
	local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
	H.check("fallback filled visible commits", text:find("  feature\n  main", 1, true) ~= nil, text)
	L:close()
end)

H.test("navigation and selection", function()
	local log = fake_branches({}, true)
	local L, _, win, selected = open_log(log)
	H.check("prev at top is false", L:prev_commit() == false)
	H.check("next", L:next_commit() and L:current().hash == c4 and selected[#selected].hash == c4)
	H.check("cursor on block start", api.nvim_win_get_cursor(win)[1] == L.starts[2])
	L:next_commit()
	L:next_commit()
	L:next_commit()
	H.check("last commit", L:current().hash == c1)
	H.check("next at end is false", L:next_commit() == false)
	H.check("prev", L:prev_commit() and L:current().hash == c2)
	-- moving the cursor line by line selects after the debounce
	local n = #selected
	api.nvim_win_set_cursor(win, { L.starts[1] + 1, 0 })
	vim.api.nvim_exec_autocmds("CursorMoved", { buffer = api.nvim_win_get_buf(win) })
	H.wait(1000, function()
		return #selected > n
	end)
	H.check("cursor move selects", L:current().hash == c5, L:current() and L:current().hash)
	-- restore
	api.nvim_win_set_cursor(win, { L.starts[3] + 1, 0 })
	L:_select(3)
	local st = L:state()
	L:close()
	H.check("state", st.hash == c3 and st.offset == 1, st)
	local L2, _, win2, sel2 = open_log(log, { state = st })
	H.check("restored selection", sel2[1] and sel2[1].hash == c3 and #sel2 == 1, #sel2)
	H.check("restored cursor", api.nvim_win_get_cursor(win2)[1] == L2.starts[3] + 1)
	L2:close()
end)

H.test("no history -> on_empty", function()
	local log = fake_branches({}, true)
	local empty = false
	local L = open_log(log, {
		path = "missing.txt",
		on_empty = function()
			empty = true
		end,
	})
	H.check("on_empty called", empty)
	L:close()
end)

H.test("parse_record", function()
	local log = require("diff_view.log")
	local c, e = log.parse_record("abc123\031abc\031p1 p2\031Name\031100\031Comm\031200\031Subj\0\nR090\0old.txt\0new.txt\0")
	H.check("fields", c and c.hash == "abc123" and #c.parents == 2 and c.author_time == 100 and c.subject == "Subj", c)
	H.check("rename entry", e and e.status == "R" and e.old_path == "old.txt" and e.path == "new.txt", e)
	c, e = log.parse_record("abc123\031abc\031\031N\031100\031N\031100\031merge\0")
	H.check("merge without entry", c and e == nil and #c.parents == 0)
	H.check("garbage", log.parse_record("zz") == nil)
end)

-- Real branch index (when the engine module is present): order = oldest-updated
-- branch first, then newest-updated first; detached commit -> (no branch).
local okb, real = pcall(dofile, H.plugin_root .. "/lua/diff_view/branches.lua")
if okb and type(real) == "table" and real.contains then
	H.test("real branches module ordering", function()
		package.loaded["diff_view.branches"] = real
		package.loaded["diff_view.log"] = nil
		local log = require("diff_view.log")
		local L, buf = open_log(log)
		H.wait(5000, function()
			for _, c in ipairs(L:commits()) do
				if c.branches == nil then
					return false
				end
			end
			return true
		end)
		local cs = L:commits()
		H.check("detached commit has no branch", cs[1].branches and #cs[1].branches == 0, cs[1].branches)
		-- c1 is in old (tip time 1700000000, oldest), main and feature (both tip c4 at 1700003000)
		local b1 = cs[5].branches or {}
		H.check("oldest-updated branch first", b1[1] == "old" and #b1 == 3, b1)
		local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
		H.check("(no branch) shown", text:find("(no branch)", 1, true) ~= nil)
		L:close()
	end)
else
	print("skip real branches module (not present yet)")
end

H.finish("log")

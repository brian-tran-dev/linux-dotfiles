-- :dinfo float: sections per session kind, read-only window, section jumps, sanitizing.
-- nvim --clean --headless -l pack-local/diff-view/tests/test_info.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local api = vim.api
require("diff_view.highlights").setup()
local info = require("diff_view.info")

local notes = {}
local real_notify = vim.notify
vim.notify = function(msg, ...)
	notes[#notes + 1] = msg
	return real_notify(msg, ...)
end

local function open(ctx)
	local done
	info.open(ctx, function(ok)
		done = ok
	end)
	H.wait(8000, function()
		return done ~= nil
	end)
	local st = info._state()
	return done, st, st and api.nvim_buf_get_lines(st.buf, 0, -1, false) or {}
end

local function has(lines, pat, plain)
	for _, l in ipairs(lines) do
		if l:find(pat, 1, plain) then
			return l
		end
	end
end

local function short(repo, rev)
	return vim.trim(H.git(repo, { "rev-parse", "--short", rev }))
end

----------------------------------------------------------------------------------------
-- Repository 1: linear history, upstream, working changes
----------------------------------------------------------------------------------------
local r1 = H.new_repo()
H.write(r1, "f.txt", "one\n")
H.git(r1, { "add", "-A" })
H.git(r1, { "commit", "-q", "-m", "first\n\nBody of **first**\n\n- item one\n- item two\n\n| a | b |\n|---|---|\n| 1 | 2 |" },
	H.author_env("Alice", 1700000000))
local c1 = vim.trim(H.git(r1, { "rev-parse", "HEAD" }))
H.write(r1, "f.txt", "one\ntwo\n")
local c2 = H.commit(r1, "second", "Bob", 1700001000)
H.git(r1, { "update-ref", "refs/remotes/origin/main", c1 })
H.git(r1, { "config", "branch.main.remote", "origin" })
H.git(r1, { "config", "branch.main.merge", "refs/heads/main" })
H.git(r1, { "config", "remote.origin.url", "/nonexistent/repo.git" })
H.git(r1, { "config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*" })
H.git(r1, { "tag", "-a", "v1", "-m", "Release one", c1 }, H.author_env("Alice", 1700000000))
-- working changes: 1 staged, 1 unstaged, 1 untracked
H.write(r1, "s.txt", "staged\n")
H.git(r1, { "add", "s.txt" })
H.write(r1, "f.txt", "one\ntwo\nthree\n")
H.write(r1, "u.txt", "untracked\n")

H.test("working tree vs HEAD", function()
	local ok, st, lines = open({ kind = "commit", root = r1, comparison = { mode = "working" } })
	H.check("opened", ok)
	H.check("title", lines[1] == "HEAD → Working tree", lines)
	H.check("branch line", lines[2] == "main  ↑1 ↓0 origin/main   (as of your last fetch)", lines[2])
	H.check("counts", lines[3] == "1 staged · 1 unstaged · 1 untracked", lines[3])
	H.check("HEAD commit", has(lines, "^HEAD  " .. short(r1, c2) .. "  second$") ~= nil, lines)
	H.check("meta", has(lines, "^      Bob · .+ ago %(") ~= nil)
	H.check("two sections", #st.sections == 2, st.sections)
	local title = lines[st.sections[2] + 1]
	H.check("section title", vim.startswith(title, "── " .. short(r1, c2) .. "  second ─")
		and title:gsub("─", "") == " " .. short(r1, c2) .. "  second ", title)
	H.check("(no description)", lines[st.sections[2] + 2] == "(no description)")
	local wo = vim.wo[st.win]
	H.check("soft wrap", wo.wrap and wo.linebreak and wo.breakindent)
	H.check("focused float", api.nvim_get_current_win() == st.win and api.nvim_win_get_config(st.win).relative ~= "")
	info.close()
	H.check("closed", not info.is_open())
end)

H.test(":dnow: two commits, markdown body, tables untouched", function()
	H.git(r1, { "stash", "-u", "-q" })
	local ok, st, lines = open({ kind = "commit", root = r1, comparison = { mode = "now" } })
	H.check("opened", ok)
	H.check("title", lines[1] == "HEAD~1 → HEAD")
	H.check("new line", has(lines, "^new  " .. short(r1, c2) .. "  second$") ~= nil, lines)
	H.check("old line", has(lines, "^old  " .. short(r1, c1) .. "  first$") ~= nil, lines)
	H.check("refs shown", has(lines, "HEAD -> main", true) ~= nil, lines)
	H.check("three sections", #st.sections == 3, st.sections)
	H.check("current body first", lines[st.sections[2] + 1]:find("second", 1, true) ~= nil)
	H.check("old body", has(lines, "Body of **first**", true) ~= nil and has(lines, "- item one", true) ~= nil)
	-- markdown highlights on the body; none on table rows
	local marks = api.nvim_buf_get_extmarks(st.buf, info._ns, 0, -1, { details = true })
	local md, table_row = false, false
	local trow
	for i, l in ipairs(lines) do
		if l == "| 1 | 2 |" then
			trow = i - 1
		end
	end
	for _, m in ipairs(marks) do
		local g = m[4].hl_group or ""
		if g:match("^@markup") or g:match("^@punctuation") then
			md = true
			if m[2] == trow then
				table_row = true
			end
		end
	end
	H.check("markdown highlights", md)
	H.check("table rows untouched", trow ~= nil and not table_row)
	info.close()
	H.git(r1, { "stash", "pop", "-q" })
end)

H.test(":dcmp: relation, commit lists, same commit, tag line, cap", function()
	H.git(r1, { "branch", "feature", c1 })
	H.git(r1, { "worktree", "add", "-q", r1 .. "-wt", "feature" })
	local wt = r1 .. "-wt"
	H.write(wt, "g.txt", "1\n")
	H.commit(wt, "feat one", "Carol", 1700002000)
	H.write(wt, "g.txt", "2\n")
	H.commit(wt, "feat two", "Carol", 1700003000)
	local ok, st, lines = open({ kind = "commit", root = r1, comparison = { mode = "cmp", a = "main", b = "feature" } })
	H.check("opened", ok)
	H.check("title", lines[1] == "main → feature", lines[1])
	H.check("relation", lines[2] == ("feature is 2 ahead, 1 behind main · common ancestor %s"):format(short(r1, c1)),
		lines[2])
	H.check("four sections", #st.sections == 4, st.sections)
	H.check("new group", has(lines, "^2 commits only in feature %(new%)$") ~= nil, lines)
	H.check("old group", has(lines, "^1 commit only in main %(old%)$") ~= nil)
	H.check("list line", has(lines, "  feat two · Carol, ", true) ~= nil)
	info.close()

	ok, st, lines = open({ kind = "commit", root = r1, comparison = { mode = "cmp", a = "main", b = "HEAD" } })
	H.check("same commit", has(lines, "Both sides are the same commit", true) ~= nil and #st.sections == 2, lines)
	info.close()

	ok, st, lines = open({ kind = "commit", root = r1, comparison = { mode = "cmp", a = "v1", b = "main" } })
	H.check("tag line", has(lines, "tag v1: Release one", true) ~= nil, lines)
	info.close()

	-- 503 commits only in "big" (fast-import: one process)
	local stream = { "commit refs/heads/big", "committer T <t@example.com> 1700005000 +0000", "data 2", "b1", "from " .. c2, "" }
	for i = 2, 503 do
		local msg = "b" .. i
		vim.list_extend(stream, { "commit refs/heads/big", "committer T <t@example.com> 1700005000 +0000", "data " .. #msg, msg, "" })
	end
	H.git(r1, { "fast-import", "--quiet" }, nil, table.concat(stream, "\n") .. "\n")
	ok, st, lines = open({ kind = "commit", root = r1, comparison = { mode = "cmp", a = "main", b = "big" } })
	H.check("cap header", has(lines, "^503 commits only in big %(new%)$") ~= nil, lines[#lines])
	H.check("… 3 more", has(lines, "^  … 3 more$") ~= nil)
	H.check("0 only in main", has(lines, "^0 commits only in main %(old%)$") ~= nil)
	info.close()
end)

H.test("merge commit, committer line, escapes sanitized", function()
	local repo = H.new_repo()
	H.write(repo, "a", "1\n")
	H.commit(repo, "root", "A", 1700000000)
	H.git(repo, { "checkout", "-q", "-b", "side" })
	H.write(repo, "b", "1\n")
	H.commit(repo, "side", "A", 1700000100)
	H.git(repo, { "checkout", "-q", "main" })
	H.write(repo, "c", "1\n")
	H.commit(repo, "main", "A", 1700000200)
	local env = H.author_env("Alice", 1700000300)
	env.GIT_COMMITTER_NAME = "Mallory"
	H.git(repo, { "merge", "-q", "--no-ff", "-m", "Evil \27[31mred\27[0m merge\n\nbody \27]0;title\7 text", "side" }, env)
	local ok, st, lines = open({ kind = "commit", root = repo, comparison = { mode = "now" } })
	H.check("opened", ok)
	H.check("merge parents", has(lines, "Merge of %x+ %+ %x+  %(old side = first parent%)") ~= nil, lines)
	H.check("committed by", has(lines, "Committed by Mallory", true) ~= nil)
	local text = table.concat(lines, "\n")
	H.check("no escape codes", not text:find("\27", 1, true) and not text:find("\7", 1, true))
	H.check("cleaned subject", has(lines, "Evil red merge", true) ~= nil)
	H.check("cleaned body", has(lines, "body  text", true) ~= nil, lines)
	info.close()
end)

H.test(":diffLog: this/prev with rename note; first commit", function()
	local lc = { hash = c2, path = "b.txt", prev = { hash = c1, path = "a.txt" } }
	local ok, st, lines = open({ kind = "log", root = r1, commit = lc })
	H.check("opened", ok)
	H.check("title is path", lines[1] == "b.txt")
	H.check("this", has(lines, "^this  " .. short(r1, c2) .. "  second$") ~= nil, lines)
	H.check("prev", has(lines, "^prev  " .. short(r1, c1) .. "  first$") ~= nil)
	H.check("was note", has(lines, " · was a.txt$") ~= nil)
	H.check("three sections", #st.sections == 3)
	info.close()
	ok, st, lines = open({ kind = "log", root = r1, commit = { hash = c1, path = "a.txt" } })
	H.check("first commit: two sections", ok and #st.sections == 2 and not has(lines, "^prev"), lines)
	info.close()
end)

----------------------------------------------------------------------------------------
-- Conflicts
----------------------------------------------------------------------------------------
local function diverged()
	local repo = H.new_repo()
	H.write(repo, "f", "a\nb\nc\n")
	H.commit(repo, "base commit", "A", 1700000000)
	H.git(repo, { "checkout", "-q", "-b", "feature" })
	H.write(repo, "f", "a\nFEAT\nc\n")
	H.commit(repo, "feat change", "Fay", 1700000100)
	H.git(repo, { "checkout", "-q", "main" })
	H.write(repo, "f", "a\nMAIN\nc\n")
	H.commit(repo, "main change", "Max", 1700000200)
	return repo
end

local function git_may_fail(repo, args, env)
	return H.real_system(vim.list_extend({ "git", "-C", repo }, args), { env = env, text = true }):wait()
end

H.test("conflict: merge", function()
	local repo = diverged()
	git_may_fail(repo, { "merge", "feature" }, H.author_env("A", 1700000300))
	local ok, st, lines = open({ kind = "conflict", root = repo, conflict_files = { { path = "f", status = "UU" } } })
	H.check("opened", ok)
	H.check("title", lines[1] == "Merging feature into main", lines[1])
	H.check("incoming", has(lines, "^incoming  %x+  feat change  %(theirs, right pane%)$") ~= nil, lines)
	H.check("onto", has(lines, "^onto      %x+  main change  %(ours, left pane%)$") ~= nil)
	H.check("base", has(lines, "^base      %x+  base commit$") ~= nil)
	H.check("incoming body first", #st.sections == 3 and lines[st.sections[2] + 1]:find("feat change", 1, true) ~= nil)
	info.close()
	ok, st, lines = open({ kind = "conflict", root = repo, view = "single", conflict_files = {} })
	H.check("single view pane words", has(lines, "(theirs, blue)", true) ~= nil and has(lines, "(ours, green)", true) ~= nil)
	info.close()
end)

H.test("conflict: rebase", function()
	local repo = diverged()
	H.git(repo, { "checkout", "-q", "feature" })
	git_may_fail(repo, { "rebase", "main" }, H.author_env("A", 1700000300))
	local ok, st, lines = open({ kind = "conflict", root = repo, conflict_files = { { path = "f", status = "UU" } } })
	H.check("opened", ok)
	H.check("title", lines[1] == "Rebasing feature onto main · step 1 of 1", lines[1])
	H.check("incoming = replayed commit", has(lines, "^incoming  %x+  feat change") ~= nil, lines)
	H.check("onto = main", has(lines, "^onto      %x+  main change") ~= nil)
	H.check("sections", #st.sections == 3)
	info.close()
end)

H.test("conflict: stash pop has one body section", function()
	local repo = H.new_repo()
	H.write(repo, "f", "a\nb\nc\n")
	H.commit(repo, "base commit", "A", 1700000000)
	H.write(repo, "f", "a\nSTASH\nc\n")
	H.git(repo, { "stash", "-q" })
	H.write(repo, "f", "a\nCOMMIT\nc\n")
	H.commit(repo, "commit change", "A", 1700000100)
	git_may_fail(repo, { "stash", "pop" })
	local ok, st, lines = open({ kind = "conflict", root = repo, conflict_files = { { path = "f", status = "UU" } } })
	H.check("opened", ok)
	H.check("title", lines[1] == "Applying a stash", lines)
	H.check("no incoming", not has(lines, "^incoming"))
	H.check("two sections", #st.sections == 2, st.sections)
	info.close()
end)

----------------------------------------------------------------------------------------
-- Window behaviour
----------------------------------------------------------------------------------------
H.test("read-only, yank, section jumps, q, toggle", function()
	local ok, st, lines = open({ kind = "commit", root = r1, comparison = { mode = "now" } })
	H.check("opened", ok)
	local buf = st.buf
	H.check("not modifiable", not vim.bo[buf].modifiable)
	api.nvim_win_set_cursor(st.win, { 1, 0 })
	local errs = 0
	for _, keys in ipairs({ "x", "dd", "p", "ifoo<Esc>", "u", "J" }) do
		local okk = pcall(api.nvim_feedkeys, vim.keycode(keys), "mx", false)
		if not okk then
			errs = errs + 1
		end
	end
	H.check("edit keys do nothing", errs == 0 and vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), lines))
	api.nvim_feedkeys("yy", "nx", false)
	H.check("yank works", vim.fn.getreg('"') == lines[1] .. "\n", vim.fn.getreg('"'))
	local leader = vim.g.mapleader or "\\"
	api.nvim_feedkeys(leader .. "j", "mx", false)
	H.check("<leader>j to section 2", api.nvim_win_get_cursor(st.win)[1] == st.sections[2] + 1)
	api.nvim_feedkeys(leader .. "j", "mx", false)
	H.check("<leader>j to section 3", api.nvim_win_get_cursor(st.win)[1] == st.sections[3] + 1)
	notes = {}
	api.nvim_feedkeys(leader .. "j", "mx", false)
	H.check("no more sections", notes[#notes] == "No more sections", notes)
	api.nvim_feedkeys(leader .. "k", "mx", false)
	H.check("<leader>k back", api.nvim_win_get_cursor(st.win)[1] == st.sections[2] + 1)
	api.nvim_feedkeys("q", "mx", false)
	H.check("q closes", not info.is_open())
	-- toggle: open, then toggle closes
	local done
	info.toggle({ kind = "commit", root = r1, comparison = { mode = "now" } }, function(o)
		done = o
	end)
	H.wait(5000, function()
		return done ~= nil
	end)
	H.check("toggle opens", info.is_open())
	info.toggle({ kind = "commit", root = r1, comparison = { mode = "now" } })
	H.check("toggle closes", not info.is_open())
	-- <Esc> closes in normal mode
	ok, st = open({ kind = "commit", root = r1, comparison = { mode = "now" } })
	api.nvim_feedkeys(vim.keycode("<Esc>"), "mx", false)
	H.check("<Esc> closes", not info.is_open())
end)

H.test("no commits yet", function()
	local repo = H.new_repo()
	H.write(repo, "x", "1\n")
	local ok, st, lines = open({ kind = "commit", root = repo, comparison = { mode = "working" } })
	H.check("opened", ok)
	H.check("no commits line", lines[2] == "No commits yet on main", lines)
	H.check("header only", #st.sections == 1)
	info.close()
end)

vim.notify = real_notify
H.finish("info")

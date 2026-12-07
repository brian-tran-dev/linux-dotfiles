-- Comparisons and git hardening: nvim --clean --headless -l pack-local/diff-view/tests/test_status.lua
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local git = require("diff_view.git")
local status = require("diff_view.status")

-- record every argv/env spawned through git.lua
local spawned = {}
git.system = function(cmd, o, cb)
	spawned[#spawned + 1] = { cmd = cmd, env = o and o.env }
	return H.real_system(cmd, o, cb)
end

local function sync(fn, ...)
	local res, done = nil, false
	local args = { ... }
	args[#args + 1] = function(a, b)
		res = { a, b }
		done = true
	end
	fn(unpack(args))
	assert(vim.wait(5000, function()
		return done
	end, 5), "timeout")
	return res[1], res[2]
end

local function by_path(files)
	local m = {}
	for _, f in ipairs(files) do
		m[f.path] = f
	end
	return m
end

H.test("working changes: two-column status", function()
	local repo = H.new_repo()
	H.write(repo, "keep.txt", "1\n2\n3\n")
	H.write(repo, "staged.txt", "a\n")
	H.write(repo, "unstaged.txt", "a\n")
	H.write(repo, "both.txt", "a\n")
	H.write(repo, "old/name.txt", "one\ntwo\nthree\nfour\nfive\nsix\n")
	H.write(repo, "move/src.lua", "x = 1\ny = 2\nz = 3\nw = 4\n")
	H.write(repo, ".gitignore", "ignored.log\n")
	H.commit(repo, "init")
	H.write(repo, "staged.txt", "a\nb\n")
	H.git(repo, { "add", "staged.txt" })
	H.write(repo, "unstaged.txt", "a\nchanged\n")
	H.write(repo, "both.txt", "a\nstaged\n")
	H.git(repo, { "add", "both.txt" })
	H.write(repo, "both.txt", "a\nstaged\nunstaged\n")
	H.write(repo, "new.txt", "new\n")
	H.git(repo, { "add", "new.txt" })
	H.git(repo, { "mv", "old/name.txt", "renamed.txt" })
	H.write(repo, "renamed.txt", "one\ntwo\nthree\nfour\nfive\nsix\nseven\n")
	-- unstaged move: file moved on disk, not added
	vim.uv.fs_rename(repo .. "/move/src.lua", repo .. "/move/dst.lua")
	H.write(repo, "untracked.md", "hello\n")
	H.write(repo, "ignored.log", "nope\n")
	local index_before = H.git(repo, { "ls-files", "-s" })

	local files, err = sync(status.working, repo)
	H.check("listing succeeded", files ~= nil, err)
	local m = by_path(files)
	H.check("M  staged", m["staged.txt"] and m["staged.txt"].status == "M ", m["staged.txt"])
	H.check(" M unstaged", m["unstaged.txt"] and m["unstaged.txt"].status == " M", m["unstaged.txt"])
	H.check("MM both", m["both.txt"] and m["both.txt"].status == "MM", m["both.txt"])
	H.check("A  new staged file", m["new.txt"] and m["new.txt"].status == "A ", m["new.txt"])
	H.check("RM staged rename then edited", m["renamed.txt"] and m["renamed.txt"].status == "RM", m["renamed.txt"])
	H.check("rename keeps old path", m["renamed.txt"] and m["renamed.txt"].old_path == "old/name.txt")
	H.check(" R unstaged move", m["move/dst.lua"] and m["move/dst.lua"].status == " R", m["move/dst.lua"])
	H.check("unstaged move old path", m["move/dst.lua"] and m["move/dst.lua"].old_path == "move/src.lua")
	H.check("old path of unstaged move not listed separately", m["move/src.lua"] == nil)
	H.check("?? untracked", m["untracked.md"] and m["untracked.md"].status == "??", m["untracked.md"])
	H.check("ignored file hidden", m["ignored.log"] == nil)
	H.check("unchanged file hidden", m["keep.txt"] == nil)
	H.check("counts filled", m["both.txt"] and m["both.txt"].added == 2 and m["both.txt"].removed == 0, m["both.txt"])
	H.check("untracked counts", m["untracked.md"] and m["untracked.md"].added == 1)
	H.check("old ref for modified", m["unstaged.txt"].old_ref == "HEAD:unstaged.txt")
	H.check("old ref follows rename", m["renamed.txt"].old_ref == "HEAD:old/name.txt")
	H.check("no old ref for untracked", m["untracked.md"].old_ref == nil)
	H.check("working tree side", m["unstaged.txt"].worktree == true)
	H.check("real index unchanged", H.git(repo, { "ls-files", "-s" }) == index_before)
	local leftovers = vim.fn.glob(vim.fn.fnamemodify(vim.fn.tempname(), ":h") .. "/*-dv-index*", false, true)
	H.check("temporary index deleted", #leftovers == 0, leftovers)
end)

H.test("commit comparisons: one letter", function()
	local repo = H.new_repo()
	H.write(repo, "a.txt", "1\n")
	H.write(repo, "gone.txt", "bye\n")
	local c1 = H.commit(repo, "one")
	H.write(repo, "a.txt", "1\n2\n")
	H.write(repo, "b.txt", "new\n")
	vim.fn.delete(repo .. "/gone.txt")
	local c2 = H.commit(repo, "two")
	local files = sync(status.commits, repo, c1, c2)
	local m = by_path(files)
	H.check("M", m["a.txt"] and m["a.txt"].status == "M")
	H.check("A", m["b.txt"] and m["b.txt"].status == "A" and m["b.txt"].old_ref == nil)
	H.check("D", m["gone.txt"] and m["gone.txt"].status == "D" and m["gone.txt"].deleted)
	H.check("refs", m["a.txt"].old_ref == c1 .. ":a.txt" and m["a.txt"].new_ref == c2 .. ":a.txt")
	H.check("blob ids", m["a.txt"].old_sha ~= nil and m["a.txt"].new_sha ~= nil)
	local a, b = sync(status.now_revs, repo)
	H.check(":dnow revs", a == c1 and b == c2, { a, b })
end)

H.test(":dnow on the first commit compares with the empty tree", function()
	local repo = H.new_repo()
	H.write(repo, "a.txt", "1\n")
	local c1 = H.commit(repo, "one")
	local a, b = sync(status.now_revs, repo)
	H.check("empty tree", a == "4b825dc642cb6eb9a060e54bf8d69288fbee4904" and b == c1, { a, b })
	local files = sync(status.commits, repo, a, b)
	H.check("added against empty tree", #files == 1 and files[1].status == "A")
end)

H.test(":dsingle: commit and parent, commit list", function()
	local repo = H.new_repo()
	H.write(repo, "a.txt", "1\n")
	local c1 = H.commit(repo, "one")
	H.write(repo, "a.txt", "2\n")
	local c2 = H.commit(repo, "two")
	H.write(repo, "a.txt", "3\n")
	local c3 = H.commit(repo, "three")
	local a, b = sync(status.commit_revs, repo, c2:sub(1, 8))
	H.check("short hash → full ids", a == c1 and b == c2, { a, b })
	a, b = sync(status.commit_revs, repo, "HEAD~1")
	H.check("relative revision", a == c1 and b == c2)
	H.git(repo, { "branch", "topic", c2 })
	a, b = sync(status.commit_revs, repo, "topic")
	H.check("branch → its tip", b == c2)
	a, b = sync(status.commit_revs, repo, c1)
	H.check("first commit: empty tree", a == "4b825dc642cb6eb9a060e54bf8d69288fbee4904" and b == c1)
	a, b = sync(status.commit_revs, repo, "nope")
	H.check("unknown revision", a == nil and b == nil)
	a, b = sync(status.commit_revs, repo, "--output=/tmp/x")
	H.check("leading dash refused", a == nil and b == nil)
	local list = sync(status.commit_list, repo, 100)
	H.check("newest first", #list == 3 and list[1].hash == c3 and list[3].hash == c1, list)
	H.check("fields", list[1].subject == "three" and list[1].short ~= "" and list[1].date:match("^%d+%-%d+%-%d+$") and list[1].author ~= "", list[1])
	H.check("refs", list[1].refs:find("HEAD", 1, true) ~= nil and list[2].refs:find("topic", 1, true) ~= nil, { list[1].refs, list[2].refs })
	list = sync(status.commit_list, repo, 2)
	H.check("capped", #list == 2)
end)

H.test("conflicts listing", function()
	local repo = H.new_repo()
	H.write(repo, "c.txt", "base\n")
	H.commit(repo, "base")
	H.git(repo, { "checkout", "-q", "-b", "other" })
	H.write(repo, "c.txt", "theirs\n")
	H.commit(repo, "theirs")
	H.git(repo, { "checkout", "-q", "main" })
	H.write(repo, "c.txt", "ours\n")
	H.commit(repo, "ours")
	local mr = H.real_system({ "git", "-C", repo, "merge", "other" }, { text = true, env = H.author_env() }):wait()
	H.check("merge conflicted", mr.code ~= 0, mr.stdout .. mr.stderr)
	local files = sync(status.conflicts, repo)
	H.check("one unmerged file", #files == 1 and files[1].path == "c.txt" and files[1].status == "UU", files)
end)

H.test("paths with spaces, unicode and leading dash", function()
	local repo = H.new_repo()
	H.write(repo, "-dash.txt", "1\n")
	H.write(repo, "sp ace/ü file.txt", "1\n")
	H.commit(repo, "init")
	H.write(repo, "-dash.txt", "2\n")
	H.write(repo, "sp ace/ü file.txt", "2\n")
	local files = sync(status.working, repo)
	local m = by_path(files)
	H.check("dash path", m["-dash.txt"] ~= nil, files)
	H.check("unicode path", m["sp ace/ü file.txt"] ~= nil)
end)

H.test("cat-file batch: contents, missing, binary", function()
	local repo = H.new_repo()
	H.write(repo, "a.txt", "hello\nworld\n")
	local f = assert(io.open(repo .. "/bin.dat", "wb"))
	f:write("a\0b\0\n\0")
	f:close()
	H.commit(repo, "init")
	local cf = git.catfile(repo)
	local got = {}
	cf:get("HEAD:a.txt", function(c)
		got[1] = c or false
	end)
	cf:get("HEAD:missing", function(c)
		got[2] = c or false
	end)
	cf:get("HEAD:bin.dat", function(c)
		got[3] = c or false
	end)
	vim.wait(3000, function()
		return got[3] ~= nil
	end, 5)
	H.check("content", got[1] == "hello\nworld\n", got[1])
	H.check("missing -> nil", got[2] == false)
	H.check("binary-safe", got[3] == "a\0b\0\n\0")
	cf:stop()
end)

H.test("every git call is hardened", function()
	local bad = {}
	for _, s in ipairs(spawned) do
		local line = table.concat(s.cmd, " ")
		if s.cmd[1] == "git" then
			if not line:find("protocol.allow=never", 1, true)
				or not line:find("core.fsmonitor=false", 1, true)
				or not line:find("--no-pager", 1, true)
			then
				bad[#bad + 1] = line
			end
			if line:find(" diff ", 1, true) and not line:find("--no-ext-diff --no-textconv", 1, true) then
				bad[#bad + 1] = line
			end
			local env = s.env or {}
			if env.GIT_TERMINAL_PROMPT ~= "0" or env.GIT_OPTIONAL_LOCKS ~= "0" then
				bad[#bad + 1] = "env: " .. line
			end
			for _, a in ipairs(s.cmd) do
				if a == "commit" or a == "checkout" or a == "reset" or a == "stash" or a == "fetch" then
					bad[#bad + 1] = "forbidden: " .. line
				end
			end
		end
	end
	H.check("spawned some git", #spawned > 5, #spawned)
	H.check("all hardened", #bad == 0, bad)
end)

H.finish("status")

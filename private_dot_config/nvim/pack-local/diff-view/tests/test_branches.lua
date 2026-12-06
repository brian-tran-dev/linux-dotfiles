-- Branch index tests: nvim --clean --headless -l pack-local/diff-view/tests/test_branches.lua
-- Generated repositories with merges; the Rust index and the fallback must both equal
-- `git for-each-ref --contains` with the display ordering (oldest-updated branch first,
-- then newest-updated first). Detached commits show no branch; symbolic refs are skipped.
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local branches = require("diff_view.branches")
local git = require("diff_view.git")

local T0 = 1700000000

local function commit_at(repo, msg, t)
	H.write(repo, msg .. ".txt", msg .. "\n")
	H.git(repo, { "add", "-A" })
	H.git(repo, { "commit", "-q", "-m", msg }, H.author_env("Dev", t))
	return vim.trim(H.git(repo, { "rev-parse", "HEAD" }))
end

--- Expected names for a commit, computed independently from git.
local function expected(repo, hash)
	local out = H.git(repo, {
		"for-each-ref",
		"--contains",
		hash,
		"--format=%(committerdate:unix) %(refname:short) %(symref)",
		"refs/heads",
		"refs/remotes",
	})
	local refs = {}
	for line in out:gmatch("[^\n]+") do
		local t, name, sym = line:match("^(%d+) (%S+) ?(%S*)$")
		if t and (sym == nil or sym == "") then
			refs[#refs + 1] = { t = tonumber(t), name = name }
		end
	end
	table.sort(refs, function(a, b)
		if a.t ~= b.t then
			return a.t > b.t
		end
		return a.name < b.name
	end)
	local names = {}
	if #refs > 0 then
		names[1] = refs[#refs].name
		for i = 1, #refs - 1 do
			names[#names + 1] = refs[i].name
		end
	end
	return names
end

local function make_repo()
	local repo = H.new_repo()
	local c1 = commit_at(repo, "c1", T0)
	local c2 = commit_at(repo, "c2", T0 + 10)
	H.git(repo, { "branch", "old-topic" }) -- tip c2, oldest update
	H.git(repo, { "checkout", "-q", "-b", "feature" })
	local f1 = commit_at(repo, "f1", T0 + 20)
	local f2 = commit_at(repo, "f2", T0 + 30)
	H.git(repo, { "checkout", "-q", "main" })
	local c3 = commit_at(repo, "c3", T0 + 40)
	H.git(repo, { "merge", "-q", "--no-ff", "-m", "merge feature", "feature" }, H.author_env("Dev", T0 + 50))
	local m = vim.trim(H.git(repo, { "rev-parse", "HEAD" }))
	H.git(repo, { "checkout", "-q", "-b", "later" })
	local l1 = commit_at(repo, "l1", T0 + 60)
	H.git(repo, { "checkout", "-q", "main" })
	-- remote-tracking refs (local only) and a symbolic origin/HEAD that must be skipped
	H.git(repo, { "update-ref", "refs/remotes/origin/main", c3 })
	H.git(repo, { "update-ref", "refs/remotes/origin/feature", f1 })
	H.git(repo, { "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main" })
	-- a commit on no branch (only reachable from a tag)
	local tree = vim.trim(H.git(repo, { "rev-parse", "HEAD^{tree}" }))
	local orphan = vim.trim(H.git(repo, { "commit-tree", tree, "-p", c1, "-m", "orphan" }, H.author_env("Dev", T0 + 70)))
	H.git(repo, { "tag", "lonely", orphan })
	return repo, { c1, c2, f1, f2, c3, m, l1, orphan }
end

local function run_index(repo, targets)
	local got
	branches.index(repo, targets, function(r)
		got = r
	end)
	H.wait(10000, function()
		return got ~= nil
	end)
	return got
end

H.test("index equals for-each-ref --contains", function()
	local repo, commits = make_repo()
	for _, mode in ipairs({ "rust", "fallback" }) do
		if mode == "rust" and not branches.available() then
			print("  (rust library not built: skipping rust mode)")
		else
			branches._force_fallback(mode == "fallback")
			local got = run_index(repo, commits)
			branches._force_fallback(false)
			H.check(mode .. ": results delivered", got ~= nil)
			if got then
				for i, h in ipairs(commits) do
					local want = expected(repo, h)
					H.check(("%s: commit %d branch order"):format(mode, i), vim.deep_equal(got[h], want), { got = got[h], want = want })
				end
				H.check(mode .. ": orphan shows no branch", vim.deep_equal(got[commits[8]], {}))
				local any_head = false
				for _, names in pairs(got) do
					for _, n in ipairs(names) do
						if n:match("HEAD") or n == "origin" then
							any_head = true
						end
					end
				end
				H.check(mode .. ": symbolic origin/HEAD skipped", not any_head)
			end
		end
	end
	vim.fn.delete(repo, "rf")
end)

H.test("contains() fallback for one commit", function()
	local repo, commits = make_repo()
	local got
	branches.contains(repo, commits[1], function(names)
		got = names
	end)
	H.wait(5000, function()
		return got ~= nil
	end)
	H.check("contains order", vim.deep_equal(got, expected(repo, commits[1])), got)
	vim.fn.delete(repo, "rf")
end)

H.test("random histories with merges (rust vs git)", function()
	if not branches.available() then
		print("  (rust library not built: skipping)")
		return
	end
	local seed = 7
	local function rnd(n)
		seed = (seed * 1103515245 + 12345) % 2147483648
		return math.floor(seed / 65536) % n
	end
	for round = 1, 3 do
		local repo = H.new_repo()
		local t = T0
		local names = { "main" }
		commit_at(repo, "root", t)
		for step = 1, 25 do
			t = t + 5
			local op = rnd(4)
			if op == 0 then
				local name = "b" .. round .. "_" .. step
				H.git(repo, { "branch", name })
				names[#names + 1] = name
			elseif op == 1 and #names > 1 then
				H.git(repo, { "checkout", "-q", names[rnd(#names) + 1] })
			elseif op == 2 and #names > 1 then
				local other = names[rnd(#names) + 1]
				pcall(H.git, repo, { "merge", "-q", "--no-ff", "-s", "ours", "-m", "m" .. step, other }, H.author_env("Dev", t))
			else
				commit_at(repo, "s" .. step, t)
			end
		end
		local all = vim.split(vim.trim(H.git(repo, { "rev-list", "--all" })), "\n")
		local got = run_index(repo, all)
		local bad = 0
		for _, h in ipairs(all) do
			if not vim.deep_equal(got and got[h], expected(repo, h)) then
				bad = bad + 1
			end
		end
		H.check(("round %d: %d commits, %d branches all match"):format(round, #all, #names), bad == 0, bad)
		vim.fn.delete(repo, "rf")
	end
end)

H.test("git hardening on branch commands", function()
	local repo = select(1, make_repo())
	local seen = {}
	local orig = git.system
	git.system = function(cmd, opts, cb)
		seen[#seen + 1] = cmd
		return orig(cmd, opts, cb)
	end
	run_index(repo, { vim.trim(H.git(repo, { "rev-parse", "HEAD" })) })
	git.system = orig
	local ok = #seen > 0
	for _, cmd in ipairs(seen) do
		local s = table.concat(cmd, " ")
		if not (s:find("protocol.allow=never", 1, true) and s:find("core.fsmonitor=false", 1, true)) then
			ok = false
		end
	end
	H.check("every branch git call is hardened", ok, seen)
	vim.fn.delete(repo, "rf")
end)

H.test("cancel stops delivery", function()
	local repo, commits = make_repo()
	local called = false
	local h = branches.index(repo, commits, function()
		called = true
	end)
	h:cancel()
	vim.wait(500)
	H.check("cancelled index never calls back", not called)
	vim.fn.delete(repo, "rf")
end)

H.finish("branches")

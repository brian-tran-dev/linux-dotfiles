-- File lists for each comparison (specs/comparisons.md, git-access.md).
-- Working changes use a temporary copy of the index in which untracked files are
-- marked intent-to-add, so unstaged moves show as " R". The real index is never written.
local git = require("diff_view.git")
local uv = vim.uv

local M = {}

---@class DVFile
---@field path string            new path (repo-relative); old path for deletions
---@field old_path string|nil    previous path for renames/moves
---@field status string          "M " / " M" / "??" / "RM" (working), "M" (commits), "UU" (conflicts)
---@field kind "working"|"commit"|"conflict"
---@field added integer|nil
---@field removed integer|nil
---@field binary boolean|nil
---@field old_sha string|nil     blob id of the old side (nil: none)
---@field new_sha string|nil     blob id of the new side (nil: working tree or none)
---@field old_mode string|nil
---@field new_mode string|nil
---@field old_ref string|nil     cat-file spec for the old side (nil: added)
---@field new_ref string|nil     cat-file spec for the new side when historical
---@field worktree boolean       new side is the working tree file
---@field deleted boolean|nil    no new side
---@field added_file boolean|nil no old side
---@field submodule boolean|nil

local ZERO = "^0+$"

--- Parse `git diff --raw -z --no-abbrev` output.
---@return { old_mode: string, new_mode: string, old_sha: string, new_sha: string, letter: string, path: string, old_path: string|nil }[]
function M.parse_raw(out)
	local items = {}
	local parts = vim.split(out, "\0", { plain = true })
	local i = 1
	while i <= #parts do
		local head = parts[i]
		if head == "" then
			i = i + 1
		else
			local om, nm, os_, ns, st = head:match("^:(%d+) (%d+) (%x+) (%x+) (%u)%d*$")
			if not om then
				i = i + 1
			else
				local item = { old_mode = om, new_mode = nm, old_sha = os_, new_sha = ns, letter = st }
				if st == "R" or st == "C" then
					item.old_path = parts[i + 1]
					item.path = parts[i + 2]
					i = i + 3
				else
					item.path = parts[i + 1]
					i = i + 2
				end
				if item.path then
					items[#items + 1] = item
				end
			end
		end
	end
	return items
end

--- Parse `git diff --numstat -z`: path -> { added, removed, binary }.
function M.parse_numstat(out)
	local res = {}
	local parts = vim.split(out, "\0", { plain = true })
	local i = 1
	while i <= #parts do
		local p = parts[i]
		local a, d, path = p:match("^([%d%-]+)\t([%d%-]+)\t(.*)$")
		if not a then
			i = i + 1
		else
			if path == "" then -- rename: old and new paths follow
				path = parts[i + 2]
				i = i + 3
			else
				i = i + 1
			end
			if path then
				res[path] = {
					added = tonumber(a) or 0,
					removed = tonumber(d) or 0,
					binary = a == "-" and d == "-",
				}
			end
		end
	end
	return res
end

local function is_zero(sha)
	return sha == nil or sha:match(ZERO) ~= nil
end

--- Run several git commands in parallel; cb(results) when all are done.
local function all(jobs, cb)
	local n, results = #jobs, {}
	if n == 0 then
		return cb(results)
	end
	for i, job in ipairs(jobs) do
		git.run(job.root, job.args, job.opts, function(res)
			results[i] = res
			n = n - 1
			if n == 0 then
				cb(results)
			end
		end)
	end
end

local function head_info(root, cb)
	git.run(root, { "rev-parse", "--verify", "-q", "HEAD" }, {}, function(res)
		local head = res.code == 0 and vim.trim(res.stdout) or nil
		cb(head ~= "" and head or nil)
	end)
end

--- Empty tree id for this repository's hash format.
function M.empty_tree(root, cb)
	git.run(root, { "hash-object", "-t", "tree", "--stdin" }, { stdin = "" }, function(res)
		cb(res.code == 0 and vim.trim(res.stdout) or "4b825dc642cb6eb9a060e54bf8d69288fbee4904")
	end)
end

--- Working changes: staged, unstaged and untracked against HEAD.
---@param root string
---@param cb fun(files: DVFile[]|nil, err: string|nil)
function M.working(root, cb)
	head_info(root, function(head)
		M.empty_tree(root, function(empty)
			local base = head or empty
			all({
				{ root = root, args = { "diff", "--cached", "--raw", "--no-abbrev", "-M", "-z", base } },
				{ root = root, args = { "ls-files", "-o", "--exclude-standard", "-z" } },
				{ root = root, args = { "rev-parse", "--git-path", "index" } },
			}, function(r)
				if r[1].code ~= 0 then
					return cb(nil, vim.trim(r[1].stderr))
				end
				local staged = M.parse_raw(r[1].stdout)
				local untracked = {}
				for _, p in ipairs(vim.split(r[2].stdout, "\0", { plain = true })) do
					if p ~= "" then
						untracked[p] = true
					end
				end
				local index_path = vim.trim(r[3].stdout)
				if index_path ~= "" and not index_path:match("^/") then
					index_path = root .. "/" .. index_path
				end
				M._unstaged(root, base, index_path, r[2].stdout, function(unstaged, counts, tmp_ok)
					cb(M._merge_working(root, head, staged, unstaged, untracked, counts, tmp_ok))
				end)
			end)
		end)
	end)
end

-- Unstaged listing + counts on a temporary index copy (untracked marked intent-to-add).
function M._unstaged(root, base, index_path, untracked_z, cb)
	local tmp = vim.fn.tempname() .. "-dv-index"
	local function cleanup()
		uv.fs_unlink(tmp)
		uv.fs_unlink(tmp .. ".lock")
	end
	local copied = index_path ~= "" and uv.fs_copyfile(index_path, tmp)
	if not copied and uv.fs_stat(index_path) then
		-- the index exists but could not be copied: no temp index
		return M._plain_unstaged(root, base, cb)
	end
	if copied then
		uv.fs_chmod(tmp, tonumber("600", 8))
	end
	local env = { GIT_INDEX_FILE = tmp }
	local function listings()
		all({
			{ root = root, args = { "diff", "--raw", "--no-abbrev", "-M", "-z" }, opts = { env = env } },
			{ root = root, args = { "diff", "--numstat", "-M", "-z", base }, opts = { env = env } },
		}, function(r)
			cleanup()
			if r[1].code ~= 0 then
				return M._plain_unstaged(root, base, cb)
			end
			cb(M.parse_raw(r[1].stdout), M.parse_numstat(r[2].stdout), true)
		end)
	end
	if untracked_z == "" then
		return listings()
	end
	git.run(
		root,
		{ "add", "-N", "--pathspec-from-file=-", "--pathspec-file-nul" },
		{ env = env, stdin = untracked_z },
		function(res)
			if res.code ~= 0 then
				cleanup()
				return M._plain_unstaged(root, base, cb)
			end
			listings()
		end
	)
end

-- Fallback without the temporary index: untracked files stay "??", moves show as " D" + "??".
function M._plain_unstaged(root, base, cb)
	all({
		{ root = root, args = { "diff", "--raw", "--no-abbrev", "-M", "-z" } },
		{ root = root, args = { "diff", "--numstat", "-M", "-z", base } },
	}, function(r)
		cb(M.parse_raw(r[1].stdout), M.parse_numstat(r[2].stdout), false)
	end)
end

function M._merge_working(root, head, staged, unstaged, untracked, counts, _tmp_ok)
	local by_path, order = {}, {}
	local function entry(path)
		local e = by_path[path]
		if not e then
			e = { path = path, x = " ", y = " ", kind = "working", worktree = true }
			by_path[path] = e
			order[#order + 1] = path
		end
		return e
	end
	for _, it in ipairs(staged) do
		local e = entry(it.path)
		e.x = it.letter == "C" and "A" or it.letter
		if it.letter == "R" then
			e.old_path = it.old_path
		end
		e.old_sha = not is_zero(it.old_sha) and it.old_sha or nil
		e.old_mode = it.old_mode
		e.new_mode = it.new_mode
		if it.letter == "A" or it.letter == "C" then
			e.added_file = true
		end
	end
	for _, it in ipairs(unstaged) do
		local e = entry(it.path)
		local letter = it.letter
		if untracked[it.path] and letter == "A" then
			e.x, e.y = "?", "?"
			e.added_file = true
		elseif letter == "R" then
			e.y = "R"
			e.old_path = e.old_path or it.old_path
			if not e.old_sha and not is_zero(it.old_sha) then
				e.old_sha = it.old_sha
			end
			if untracked[it.path] then
				e.x = " "
			end
		else
			e.y = letter
			if e.x == " " and not e.old_sha and not is_zero(it.old_sha) then
				e.old_sha = it.old_sha
			end
		end
		e.old_mode = e.old_mode or it.old_mode
		e.new_mode = it.new_mode
	end
	-- untracked files missing from the listing (temp index failed)
	for p in pairs(untracked) do
		if not by_path[p] then
			local e = entry(p)
			e.x, e.y = "?", "?"
			e.added_file = true
		end
	end
	local files = {}
	for _, p in ipairs(order) do
		local e = by_path[p]
		e.status = e.x .. e.y
		if e.x == "D" or (e.x ~= "?" and e.y == "D") then
			e.deleted = true
		end
		local c = counts[p]
		if c then
			e.added, e.removed, e.binary = c.added, c.removed, c.binary
		end
		if not e.added_file and head then
			e.old_ref = "HEAD:" .. (e.old_path or e.path)
		end
		if e.new_mode == "160000" or e.old_mode == "160000" then
			e.submodule = true
		end
		files[#files + 1] = e
	end
	return files
end

--- Commit comparison `a` → `b` (one status letter).
---@param root string
---@param a string old revision (or tree id)
---@param b string new revision
---@param cb fun(files: DVFile[]|nil, err: string|nil)
function M.commits(root, a, b, cb)
	all({
		{ root = root, args = { "diff", "--raw", "--no-abbrev", "-M", "-z", a, b } },
		{ root = root, args = { "diff", "--numstat", "-M", "-z", a, b } },
	}, function(r)
		if r[1].code ~= 0 then
			return cb(nil, vim.trim(r[1].stderr))
		end
		local counts = M.parse_numstat(r[2].stdout)
		local files = {}
		for _, it in ipairs(M.parse_raw(r[1].stdout)) do
			local letter = it.letter == "C" and "A" or it.letter
			local e = {
				path = it.path,
				old_path = it.letter == "R" and it.old_path or nil,
				status = letter,
				kind = "commit",
				worktree = false,
				old_sha = not is_zero(it.old_sha) and it.old_sha or nil,
				new_sha = not is_zero(it.new_sha) and it.new_sha or nil,
				old_mode = it.old_mode,
				new_mode = it.new_mode,
			}
			if letter == "A" then
				e.added_file = true
			else
				e.old_ref = a .. ":" .. (e.old_path or e.path)
			end
			if letter == "D" then
				e.deleted = true
			else
				e.new_ref = b .. ":" .. e.path
			end
			if it.new_mode == "160000" or it.old_mode == "160000" then
				e.submodule = true
			end
			local c = counts[it.path]
			if c then
				e.added, e.removed, e.binary = c.added, c.removed, c.binary
			end
			files[#files + 1] = e
		end
		cb(files)
	end)
end

--- Resolve the two sides of :dnow: HEAD's first parent (or the empty tree) and HEAD.
function M.now_revs(root, cb)
	M.commit_revs(root, "HEAD", cb)
end

--- `rev` (anything git resolves to a commit) and its first parent: `cb(parent, commit)`
--- with full ids; the empty tree stands in for the parent of a first commit;
--- `cb(nil, nil)` when `rev` is not a commit. Revisions starting with "-" are refused
--- (git would read them as options).
---@param rev string
---@param cb fun(parent: string|nil, commit: string|nil)
function M.commit_revs(root, rev, cb)
	if type(rev) ~= "string" or rev == "" or rev:sub(1, 1) == "-" or rev:find("[%z\n]") then
		return vim.schedule(function()
			cb(nil, nil)
		end)
	end
	git.run(root, { "rev-parse", "--verify", "-q", "--end-of-options", rev .. "^{commit}" }, {}, function(h)
		local commit = h.code == 0 and vim.trim(h.stdout) or ""
		if not commit:match("^%x+$") then
			return cb(nil, nil)
		end
		git.run(root, { "rev-parse", "--verify", "-q", "--end-of-options", commit .. "^1" }, {}, function(p)
			if p.code == 0 then
				return cb(vim.trim(p.stdout), commit)
			end
			M.empty_tree(root, function(empty)
				cb(empty, commit)
			end)
		end)
	end)
end

--- Commits reachable from HEAD, newest first, at most `max`:
--- { hash, short, author, date (YYYY-MM-DD), ago (relative), refs, subject }[].
---@param cb fun(list: table[]|nil, err: string|nil)
function M.commit_list(root, max, cb)
	git.run(root, {
		"log",
		"-z",
		"--max-count=" .. tostring(max),
		"--format=%H%x1f%h%x1f%an%x1f%ad%x1f%ar%x1f%D%x1f%s",
		"--date=short",
		"--no-show-signature",
		"HEAD",
		"--",
	}, {}, function(res)
		if res.code ~= 0 then
			return cb(nil, vim.trim(res.stderr))
		end
		local out = {}
		for rec in res.stdout:gmatch("[^%z]+") do
			local f = vim.split(rec, "\31", { plain = true })
			if #f >= 7 and f[1]:match("^%x+$") then
				out[#out + 1] = {
					hash = f[1],
					short = f[2],
					author = f[3],
					date = f[4],
					ago = f[5],
					refs = f[6],
					subject = f[7],
				}
			end
		end
		cb(out)
	end)
end

--- Unmerged files from `git status --porcelain=v2 -z`.
---@param cb fun(files: DVFile[]|nil, err: string|nil)
function M.conflicts(root, cb)
	git.run(root, { "status", "--porcelain=v2", "-z", "--untracked-files=no" }, {}, function(res)
		if res.code ~= 0 then
			return cb(nil, vim.trim(res.stderr))
		end
		local files = {}
		local parts = vim.split(res.stdout, "\0", { plain = true })
		local i = 1
		while i <= #parts do
			local p = parts[i]
			if p:sub(1, 2) == "u " then
				-- u <XY> <sub> <m1> <m2> <m3> <mW> <h1> <h2> <h3> <path>
				local fields, rest = {}, p
				for _ = 1, 10 do
					local f, r = rest:match("^(%S+) (.*)$")
					if not f then
						break
					end
					fields[#fields + 1] = f
					rest = r
				end
				if #fields == 10 then
					files[#files + 1] = {
						path = rest,
						status = fields[2],
						kind = "conflict",
						worktree = true,
						old_mode = fields[4],
					}
				end
				i = i + 1
			elseif p:sub(1, 2) == "2 " then
				i = i + 2 -- rename entries carry the original path in the next field
			else
				i = i + 1
			end
		end
		cb(files)
	end)
end

--- Revisions for :dcmp completion: local and remote branches, tags, 50 recent commits.
function M.revisions(root, cb)
	all({
		{
			root = root,
			args = {
				"for-each-ref",
				"--format=%(refname:short)%09%(symref)",
				"refs/heads",
				"refs/remotes",
				"refs/tags",
			},
		},
		{ root = root, args = { "log", "-n", "50", "--format=%h" } },
	}, function(r)
		local out = {}
		for line in r[1].stdout:gmatch("[^\n]+") do
			local name, symref = line:match("^([^\t]*)\t?(.*)$")
			if name and name ~= "" and symref == "" then -- skip symbolic refs (origin/HEAD)
				out[#out + 1] = name
			end
		end
		for line in r[2].stdout:gmatch("[^\n]+") do
			out[#out + 1] = line
		end
		cb(out)
	end)
end

return M

-- Blames the committed (HEAD) version of a file with git, asynchronously, and
-- maps that blame onto the current buffer text with an in-process diff, so
-- edits never start a git process.
local util = require("pack_local.util")
local cache = require("pack_local.cache")
local format = require("git_lens.format")

local M = {}

local uv = vim.uv
local ZERO = format.ZERO

-- Never prompt for credentials, never take optional locks (the index), never
-- use a transport. protocol.allow=never also stops partial-clone lazy fetches.
local ENV = { GIT_TERMINAL_PROMPT = "0", GIT_OPTIONAL_LOCKS = "0" }

---@param dir string
---@param args string[]
---@return string[]
function M.argv(dir, args)
	local argv = { "git", "-c", "protocol.allow=never", "-C", dir }
	return vim.list_extend(argv, args)
end

--- Run git with an argument list (never a shell). `cb(res, ms)` runs on the main
--- loop; `ms` is the process run time. Returns nil when git could not be started.
---@param dir string
---@param args string[]
---@param text boolean normalize CRLF in the output
---@param cb fun(res: vim.SystemCompleted, ms: number)
---@return vim.SystemObj|nil
local function spawn(dir, args, text, cb)
	local start = uv.hrtime()
	local ok, proc = pcall(vim.system, M.argv(dir, args), { env = ENV, text = text }, function(res)
		local ms = (uv.hrtime() - start) / 1e6
		vim.schedule(function()
			cb(res, ms)
		end)
	end)
	if ok then
		return proc
	end
	vim.schedule(function()
		cb({ code = -1, signal = 0, stdout = "", stderr = tostring(proc) }, 0)
	end)
end

-- Repo root per directory (false: not a repo, or a repo without commits), and
-- the callbacks waiting on an in-flight `rev-parse`, so several buffers of one
-- repo share one process.
local roots = {} ---@type table<string, string|false>
local waiting = {} ---@type table<string, fun(root?: string, head?: string)[]>

--- Forget cached repo roots (all, or one directory's), so the next lookup asks
--- git; lookups after this never join a `rev-parse` started before it.
---@param dir? string
function M.forget(dir)
	if dir then
		roots[dir] = nil
		waiting["dir\0" .. dir] = nil
	else
		roots, waiting = {}, {}
	end
end

--- Repo root and HEAD commit for a directory; `cb` runs on the main loop.
--- One `git rev-parse` per call wave; directories known not to be in a repo
--- answer without a process until `forget()`.
---@param dir string
---@param cb fun(root?: string, head?: string)
function M.head(dir, cb)
	local root = roots[dir]
	if root == false then
		return vim.schedule(function()
			cb(nil, nil)
		end)
	end
	local key = root or ("dir\0" .. dir)
	if waiting[key] then
		table.insert(waiting[key], cb)
		return
	end
	local cbs = { cb }
	waiting[key] = cbs
	local args = root and { "rev-parse", "HEAD" } or { "rev-parse", "--show-toplevel", "HEAD" }
	spawn(root or dir, args, true, function(res)
		if waiting[key] == cbs then
			waiting[key] = nil
		end
		local out = res.code == 0 and vim.split(vim.trim(res.stdout or ""), "\n", { plain = true }) or {}
		local top, head
		if root then
			top, head = root, out[1]
		else
			top, head = out[1], out[2]
		end
		if not head or not head:match("^%x+$") or not top or top == "" then
			top, head = nil, nil
			if root then
				-- Repo gone or HEAD unborn: forget every directory pointing at it.
				for d, r in pairs(roots) do
					if r == root then
						roots[d] = nil
					end
				end
			else
				roots[dir] = false
			end
		elseif not root then
			roots[dir] = top
		end
		for _, f in ipairs(cbs) do
			f(top, head)
		end
	end)
end

---@class GitLensCommit
---@field author? string
---@field time? integer
---@field summary? string

---@class GitLensBlame
---@field lines string[] sha per line (1-based); format.ZERO for uncommitted lines
---@field commits table<string, GitLensCommit>

---@class GitLensBase: GitLensBlame blame of the file at HEAD
---@field raw string file contents at HEAD
---@field text? string `raw` normalized like the buffer reads it (see head_text)
---@field text_key? string options `text` was normalized for

--- Parse `git blame --incremental` output. Each group is a header line
--- `<sha> <orig-line> <final-line> <count>`, then (the first time a commit is
--- seen) its metadata, and ends with a `filename` line.
---@param stdout string
---@return GitLensBlame
function M.parse_incremental(stdout)
	local lines, commits = {}, {}
	local cur
	for l in stdout:gmatch("[^\n]+") do
		local sha, final, count = l:match("^(%x+) %d+ (%d+) (%d+)$")
		if sha and (#sha == 40 or #sha == 64) then
			cur = commits[sha]
			if not cur then
				cur = {}
				commits[sha] = cur
			end
			local first = tonumber(final)
			for i = first, first + tonumber(count) - 1 do
				lines[i] = sha
			end
		elseif cur then
			local key, val = l:match("^(%S+) ?(.*)$")
			if key == "author" then
				cur.author = util.sanitize(val)
			elseif key == "author-time" then
				cur.time = tonumber(val)
			elseif key == "summary" then
				cur.summary = util.sanitize(val)
			elseif key == "filename" then
				cur = nil
			end
		end
	end
	return { lines = lines, commits = commits }
end

--- Compact serialization for the disk cache (run-length encoded lines).
---@param b GitLensBlame
---@return string
function M.encode(b)
	local shas, index, rle = {}, {}, {}
	local prev, count = nil, 0
	for i = 1, #b.lines do
		local s = b.lines[i] or ZERO
		if not index[s] then
			shas[#shas + 1] = s
			index[s] = #shas
		end
		if s == prev then
			count = count + 1
		else
			if prev then
				rle[#rle + 1] = { index[prev], count }
			end
			prev, count = s, 1
		end
	end
	if prev then
		rle[#rle + 1] = { index[prev], count }
	end
	return vim.json.encode({ v = 2, shas = shas, rle = rle, commits = b.commits })
end

---@param data string
---@return GitLensBlame|nil
function M.decode(data)
	local ok, t = pcall(vim.json.decode, data)
	if not ok or type(t) ~= "table" or t.v ~= 2 or type(t.rle) ~= "table" or type(t.shas) ~= "table" then
		return nil
	end
	local lines = {}
	for _, run in ipairs(t.rle) do
		local s = t.shas[run[1]]
		if type(s) ~= "string" or type(run[2]) ~= "number" then
			return nil
		end
		for _ = 1, run[2] do
			lines[#lines + 1] = s
		end
	end
	return { lines = lines, commits = type(t.commits) == "table" and t.commits or {} }
end

--- Number of lines git sees in `s` (a last line without newline counts).
local function count_lines(s)
	if s == "" then
		return 0
	end
	local _, n = s:gsub("\n", "\n")
	return s:byte(-1) == 10 and n or n + 1
end

--- True when `b.lines` has exactly lines 1..n.
local function complete(b, n)
	if b.lines[n + 1] ~= nil then
		return false
	end
	for i = 1, n do
		if not b.lines[i] then
			return false
		end
	end
	return true
end

---@class GitLensLoadOpts
---@field root string
---@field head string commit sha
---@field rel string repo-relative path
---@field cache_threshold_ms integer
---@field alive fun(): boolean false once this load was superseded; checked before parsing

--- Blame `rel` at commit `head` and read the file at that commit, in parallel.
--- `cb` runs on the main loop and only while `alive()` holds; it gets nil when
--- the file is not in that commit (or git failed).
---@param opts GitLensLoadOpts
---@param cb fun(base: GitLensBase|nil)
---@return vim.SystemObj[] procs running processes (kill them to cancel)
function M.load(opts, cb)
	local key = vim.fn.sha256("blame-v2\0" .. opts.head .. "\0" .. opts.rel)
	local cached = cache.read("git-lens", key)
	local b = cached and M.decode(cached) or nil
	local from_cache = b ~= nil
	local raw, failed, slow
	local procs = {}
	local left = b and 1 or 2
	local run_blame

	local function finish()
		left = left - 1
		if left > 0 then
			return
		end
		if failed or not b or not raw then
			return cb(nil)
		end
		if not complete(b, count_lines(raw)) then
			if from_cache then
				-- Damaged cache entry: blame for real.
				b, from_cache, left = nil, false, 1
				return run_blame()
			end
			return cb(nil)
		end
		if slow then
			cache.write("git-lens", key, M.encode(b))
		end
		cb({ lines = b.lines, commits = b.commits, raw = raw })
	end

	function run_blame()
		-- --no-textconv: line numbers must match the blob read below, and a
		-- repo's textconv command must not run just because a file was opened.
		local args = { "blame", "--incremental", "--no-textconv", opts.head, "--", opts.rel }
		procs[#procs + 1] = spawn(opts.root, args, true, function(res, ms)
			if not opts.alive() then
				return
			end
			if res.code == 0 then
				b = M.parse_incremental(res.stdout or "")
				slow = ms > opts.cache_threshold_ms
			else
				failed = true
			end
			finish()
		end)
	end

	procs[#procs + 1] = spawn(opts.root, { "cat-file", "blob", opts.head .. ":" .. opts.rel }, false, function(res)
		if not opts.alive() then
			return
		end
		if res.code == 0 then
			raw = res.stdout or ""
		else
			failed = true
		end
		finish()
	end)
	if not b then
		run_blame()
	end
	return procs
end

--- HEAD text as Neovim would have read it into the buffer: BOM and CRLF
--- removed when the buffer has them.
---@param base GitLensBase
---@param dos boolean buffer 'fileformat' is dos
---@param bomb boolean buffer has a BOM
---@return string
local function head_text(base, dos, bomb)
	local k = (dos and "d" or "u") .. (bomb and "b" or "")
	if base.text and base.text_key == k then
		return base.text
	end
	local t = base.raw
	if bomb and t:sub(1, 3) == "\239\187\191" then
		t = t:sub(4)
	end
	if dos then
		t = t:gsub("\r\n", "\n")
	end
	base.text, base.text_key = t, k
	return t
end

---@class GitLensRemapOpts
---@field dos? boolean buffer 'fileformat' is dos
---@field bomb? boolean buffer 'bomb'
---@field eol? boolean buffer 'eol' (default true): its last line ends with a newline

--- Map the HEAD blame onto the buffer lines: unchanged lines keep their commit
--- (at their new row), lines inside changed hunks become format.ZERO.
---@param base GitLensBase
---@param buf_lines string[]
---@param opts? GitLensRemapOpts
---@return string[] sha per buffer line (1-based)
function M.remap(base, buf_lines, opts)
	opts = opts or {}
	local old = head_text(base, opts.dos == true, opts.bomb == true)
	local cur = table.concat(buf_lines, "\n") .. (opts.eol == false and "" or "\n")
	if cur == old then
		return base.lines
	end
	local src, out = base.lines, {}
	-- Same alignment as `git blame --contents` (git's default indent heuristic),
	-- so the same lines show as uncommitted.
	local hunks = vim.text.diff(old, cur, { result_type = "indices", indent_heuristic = true }) --[[@as integer[][] ]]
	local a, b = 1, 1 -- next unmapped line in HEAD / in the buffer
	for i = 1, #hunks do
		local h = hunks[i]
		local sa, ca, sb, cb = h[1], h[2], h[3], h[4]
		-- A pure deletion (cb == 0) sits after buffer line sb; otherwise the
		-- hunk starts at sb. Lines before it are unchanged.
		local off = a - b
		for j = b, cb == 0 and sb or sb - 1 do
			out[j] = src[j + off]
		end
		for j = sb, sb + cb - 1 do
			out[j] = ZERO
		end
		b = cb == 0 and sb + 1 or sb + cb
		a = ca == 0 and sa + 1 or sa + ca
	end
	local off = a - b
	for j = b, #buf_lines do
		out[j] = src[j + off]
	end
	return out
end

return M

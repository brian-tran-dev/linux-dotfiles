-- Run: XDG_CACHE_HOME=$(mktemp -d) nvim --clean --headless -l pack-local/git-lens/tests/blame_spec.lua
-- Blame parsing, loading, the disk cache and the HEAD -> buffer remap.
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local check, git = H.check, H.git
local blame = require("git_lens.blame")
local ZERO = require("git_lens.format").ZERO

-- Reference: the porcelain parser git-lens used before (`blame --porcelain`).
local function parse_porcelain(stdout)
	local lines, commits = {}, {}
	local cur
	for _, l in ipairs(vim.split(stdout, "\n", { plain = true })) do
		if l:sub(1, 1) ~= "\t" and l ~= "" then
			local sha, final = l:match("^(%x+) %d+ (%d+)")
			if sha and #sha == 40 then
				cur = sha
				commits[sha] = commits[sha] or {}
				lines[tonumber(final)] = sha
			elseif cur then
				local key, val = l:match("^(%S+) ?(.*)$")
				local c = commits[cur]
				if key == "author" then
					c.author = require("pack_local.util").sanitize(val)
				elseif key == "author-time" then
					c.time = tonumber(val)
				elseif key == "summary" then
					c.summary = require("pack_local.util").sanitize(val)
				end
			end
		end
	end
	commits[ZERO] = nil
	return { lines = lines, commits = commits }
end

-- Repo: several commits by different authors, a rename, a root (boundary) commit,
-- an escape sequence in a summary and a file without a final newline.
local repo = H.new_repo()
local now = os.time()
local base_lines = {}
for i = 1, 30 do
	base_lines[i] = ("line %d of the original file"):format(i)
end
vim.fn.writefile(base_lines, repo .. "/a.txt")
local c1 = H.commit(repo, "root commit", "Alice", now - 50 * 86400)
local l2 = vim.deepcopy(base_lines)
l2[3], l2[4] = "bob changed three", "bob changed four"
table.insert(l2, 10, "bob inserted after nine")
vim.fn.writefile(l2, repo .. "/a.txt")
local c2 = H.commit(repo, "bob edits", "Bob", now - 40 * 86400)
git(repo, { "mv", "a.txt", "b.txt" })
local l3 = vim.deepcopy(l2)
l3[20] = "carol changed after rename"
vim.fn.writefile(l3, repo .. "/b.txt")
local c3 = H.commit(repo, "rename to b \27[31mred\27[0m", "Carol", now - 30 * 86400)
local l4 = vim.deepcopy(l3)
l4[1] = "first line by dave"
l4[#l4 + 1] = "last line by dave"
vim.fn.writefile(l4, repo .. "/b.txt", "b") -- "b": no final newline
local c4 = H.commit(repo, "dave edits", "Dave", now - 20 * 86400)

local porcelain = git(repo, { "blame", "--porcelain", c4, "--", "b.txt" })
local incremental = git(repo, { "blame", "--incremental", c4, "--", "b.txt" })
local want = parse_porcelain(porcelain)
local got = blame.parse_incremental(incremental)
check("fixture has boundary lines", porcelain:find("\nboundary\n", 1, true) ~= nil)
check("fixture follows the rename", vim.list_contains(want.lines, c1) and vim.list_contains(want.lines, c2), want.lines)
check("incremental lines equal porcelain lines", vim.deep_equal(got.lines, want.lines), { got = got.lines, want = want.lines })
check("incremental commits equal porcelain commits", vim.deep_equal(got.commits, want.commits),
	{ got = got.commits, want = want.commits })
check("all four commits present", got.commits[c1] and got.commits[c2] and got.commits[c3] and got.commits[c4] and true)
check("summary sanitized", got.commits[c3] and got.commits[c3].summary == "rename to b red", got.commits[c3])
check("line count incl. last line without newline", #got.lines == #l4, #got.lines)

-- load(): blame + file text at HEAD, in parallel; cache only slow blames.
local spy = H.spy_system()
local function load(opts)
	local result, done = nil, false
	opts.alive = opts.alive or function()
		return true
	end
	blame.load(opts, function(b)
		result, done = b, true
	end)
	vim.wait(5000, function()
		return done
	end, 5)
	return result, done
end
local n0 = spy.count()
local b = load({ root = repo, head = c4, rel = "b.txt", cache_threshold_ms = 1e9 })
check("load returns HEAD blame", b and vim.deep_equal(b.lines, want.lines), b and b.lines)
check("load returns HEAD text", b and b.raw == table.concat(l4, "\n"), b and b.raw)
check("load runs blame and cat-file", vim.deep_equal(vim.fn.sort(spy.since(n0)), { "blame", "cat-file" }), spy.since(n0))
local hardened = spy.calls[n0 + 1]
check("git argv disables transports", hardened[2] == "-c" and hardened[3] == "protocol.allow=never", hardened)
local env = spy.opts[n0 + 1].env or {}
check("git env: no prompts, no optional locks", env.GIT_TERMINAL_PROMPT == "0" and env.GIT_OPTIONAL_LOCKS == "0", env)
local blame_argv
for i = n0 + 1, spy.count() do
	if vim.list_contains(spy.calls[i], "blame") then
		blame_argv = spy.calls[i]
	end
end
check("blame runs without textconv", blame_argv and vim.list_contains(blame_argv, "--no-textconv"), blame_argv)

-- Fast blame: not cached, so a second load blames again.
n0 = spy.count()
load({ root = repo, head = c4, rel = "b.txt", cache_threshold_ms = 1e9 })
check("fast blame not cached", #spy.since(n0) == 2, spy.since(n0))
-- Slow blame (threshold below any run time): cached by (HEAD, path); later loads only read the file.
load({ root = repo, head = c4, rel = "b.txt", cache_threshold_ms = -1 })
n0 = spy.count()
local cached = load({ root = repo, head = c4, rel = "b.txt", cache_threshold_ms = -1 })
check("cache hit runs only cat-file", vim.deep_equal(spy.since(n0), { "cat-file" }), spy.since(n0))
check("cache hit gives same blame", cached and vim.deep_equal(cached.lines, want.lines)
	and vim.deep_equal(cached.commits, want.commits))
-- A damaged cache entry is ignored and replaced.
local key = vim.fn.sha256("blame-v2\0" .. c4 .. "\0" .. "b.txt")
require("pack_local.cache").write("git-lens", key, blame.encode({ lines = { c4 }, commits = {} }))
n0 = spy.count()
local repaired = load({ root = repo, head = c4, rel = "b.txt", cache_threshold_ms = -1 })
check("damaged cache entry re-blamed", repaired and vim.deep_equal(repaired.lines, want.lines)
	and vim.list_contains(spy.since(n0), "blame"), spy.since(n0))

-- Not in HEAD / not a commit -> nil.
local missing, done = load({ root = repo, head = c4, rel = "a.txt", cache_threshold_ms = 1e9 })
check("file not in HEAD gives nil", done and missing == nil)
-- Superseded: alive() false -> callback never runs and nothing is parsed.
local parsed = 0
local orig_parse = blame.parse_incremental
blame.parse_incremental = function(...)
	parsed = parsed + 1
	return orig_parse(...)
end
local called = false
blame.load({ root = repo, head = c3, rel = "b.txt", cache_threshold_ms = 1e9, alive = function()
	return false
end }, function()
	called = true
end)
vim.wait(500)
check("superseded load never parses or calls back", parsed == 0 and not called, { parsed = parsed, called = called })
blame.parse_incremental = orig_parse
vim.system = H.real_system

-- remap(): unit cases.
local A, B, C = ("a"):rep(40), ("b"):rep(40), ("c"):rep(40)
local base = { lines = { A, A, B, B, C }, commits = {}, raw = "1\n2\n3\n4\n5\n" }
local function rm(lines, opts)
	return blame.remap(base, lines, opts)
end
check("remap unchanged returns HEAD blame", rm({ "1", "2", "3", "4", "5" }) == base.lines)
check("remap insert", vim.deep_equal(rm({ "1", "2", "x", "3", "4", "5" }), { A, A, ZERO, B, B, C }))
check("remap insert at top", vim.deep_equal(rm({ "x", "y", "1", "2", "3", "4", "5" }), { ZERO, ZERO, A, A, B, B, C }))
check("remap append", vim.deep_equal(rm({ "1", "2", "3", "4", "5", "x" }), { A, A, B, B, C, ZERO }))
check("remap delete first", vim.deep_equal(rm({ "2", "3", "4", "5" }), { A, B, B, C }))
check("remap delete middle", vim.deep_equal(rm({ "1", "2", "4", "5" }), { A, A, B, C }))
check("remap delete last", vim.deep_equal(rm({ "1", "2", "3", "4" }), { A, A, B, B }))
check("remap change", vim.deep_equal(rm({ "1", "2", "3", "y", "5" }), { A, A, B, ZERO, C }))
check("remap mixed", vim.deep_equal(rm({ "0", "1", "3", "z", "5", "6" }), { ZERO, A, B, ZERO, C, ZERO }))
check("remap everything replaced", vim.deep_equal(rm({ "p", "q" }), { ZERO, ZERO }))
check("remap empty buffer", vim.deep_equal(rm({ "" }), { ZERO }))
local crlf = { lines = { A, B }, commits = {}, raw = "1\r\n2\r\n" }
check("remap dos buffer ignores CRLF", vim.deep_equal(blame.remap(crlf, { "1", "2" }, { dos = true }), { A, B }))
check("remap unix buffer sees CR", vim.deep_equal(blame.remap(crlf, { "1", "2" }, { dos = false }), { ZERO, ZERO }))
local noeol = { lines = { A, B }, commits = {}, raw = "1\n2" }
check("remap noeol HEAD, noeol buffer", vim.deep_equal(blame.remap(noeol, { "1", "2" }, { eol = false }), { A, B }))
check("remap noeol HEAD, newline added", vim.deep_equal(blame.remap(noeol, { "1", "2" }, { eol = true }), { A, ZERO }))
check("remap newline removed", vim.deep_equal(blame.remap(base, { "1", "2", "3", "4", "5" }, { eol = false }),
	{ A, A, B, B, ZERO }))
local bom = { lines = { A, B }, commits = {}, raw = "\239\187\1911\n2\n" }
check("remap BOM", vim.deep_equal(blame.remap(bom, { "1", "2" }, { bomb = true }), { A, B }))

-- remap() equals `git blame --porcelain --contents -` (the old way) on real edits.
local head_blame = { lines = got.lines, commits = got.commits, raw = git(repo, { "cat-file", "blob", c4 .. ":b.txt" }) }
local function git_contents(lines, eol)
	local out = git(repo, { "-c", "diff.algorithm=myers", "-c", "diff.indentHeuristic=true", "blame", "--porcelain",
		"--contents", "-", "--", "b.txt" }, nil, table.concat(lines, "\n") .. (eol and "\n" or ""))
	return parse_porcelain(out).lines
end
local edits = {
	function(t) table.insert(t, 5, "new line") end,
	function(t) table.remove(t, 1) end,
	function(t) t[12] = "changed" end,
	function(t) t[#t + 1] = "appended" end,
	function(t) table.insert(t, 1, "top") table.insert(t, 1, "top2") end,
	function(t) for _ = 1, 5 do table.remove(t, 8) end end,
	function(t) table.insert(t, 15, t[14]) end, -- duplicate of a neighbour (ambiguous alignment)
}
math.randomseed(1234)
local pool = { "", "end", "  return x", "line 7 of the original file", "local function f()", "}" }
for _ = 1, 25 do
	edits[#edits + 1] = function(t)
		for _ = 1, math.random(1, 4) do
			local at = math.random(1, #t)
			local op = math.random(3)
			if op == 1 then
				table.insert(t, at, pool[math.random(#pool)])
			elseif op == 2 and #t > 1 then
				table.remove(t, at)
			else
				t[at] = pool[math.random(#pool)]
			end
		end
	end
end
local mismatches = {}
for i, edit in ipairs(edits) do
	local t = vim.deepcopy(l4)
	edit(t)
	for _, eol in ipairs({ true, false }) do
		local mine = blame.remap(head_blame, t, { eol = eol })
		local theirs = git_contents(t, eol)
		if not vim.deep_equal(mine, theirs) then
			mismatches[#mismatches + 1] = { edit = i, eol = eol, mine = mine, git = theirs }
		end
	end
end
check(("remap equals git blame --contents on %d edits"):format(#edits), #mismatches == 0, mismatches[1])

-- Cache encoding round trip.
local enc = blame.encode({ lines = { "a", "a", "b" }, commits = { a = { author = "A" } } })
local dec = blame.decode(enc)
check("cache encode/decode", dec and vim.deep_equal(dec.lines, { "a", "a", "b" }) and dec.commits.a.author == "A")
check("cache decode rejects old format", blame.decode(vim.json.encode({ v = 1, shas = {}, rle = {} })) == nil)

H.finish({ repo })

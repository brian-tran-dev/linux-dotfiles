-- :dinfo — commit/branch information for the current comparison in a focused,
-- read-only floating window with PencilSoft-style soft wrap.
-- Sections (moved between with <leader>j / <leader>k): header → current (new/right)
-- commit body → other commit body (→ :dcmp commit lists). Conflicts: incoming first.
-- All git text is sanitized; no signature checks (no gpg), no network.
local api = vim.api
local uv = vim.uv
local util = require("diff_view.util")
local git = require("diff_view.git")

local M = {}

local ns = api.nvim_create_namespace("diff_view_info")
local LIST_CAP = 500
local MD_MAX_LINES = 5000

local state = nil ---@type { win: integer, buf: integer, lines: string[], sections: integer[], kind: string }|nil
local token = 0 -- bumped on every open/close; stale async results are dropped

----------------------------------------------------------------------------------------
-- Git helpers
----------------------------------------------------------------------------------------

local function one_line(s)
	return (util.sanitize(s or ""):gsub("[\r\n\t]+", " "))
end

local COMMIT_FMT = "--format=%H%x00%h%x00%P%x00%an%x00%at%x00%cn%x00%ct%x00%D%x00%s%x00%b"

---@class DVInfoCommit
---@field hash string
---@field short string
---@field parents string[]
---@field author string
---@field author_time integer
---@field committer string
---@field committer_time integer
---@field refs string
---@field subject string
---@field body string

function M.parse_commit(out)
	local fields, pos = {}, 1
	for _ = 1, 9 do
		local nul = out:find("\0", pos, true)
		if not nul then
			return nil
		end
		fields[#fields + 1] = out:sub(pos, nul - 1)
		pos = nul + 1
	end
	if not fields[1]:match("^%x+$") then
		return nil
	end
	local body = util.sanitize(out:sub(pos)):gsub("\r\n", "\n"):gsub("%s+$", "")
	return {
		hash = fields[1],
		short = fields[2],
		parents = vim.split(fields[3], " ", { plain = true, trimempty = true }),
		author = one_line(fields[4]),
		author_time = tonumber(fields[5]) or 0,
		committer = one_line(fields[6]),
		committer_time = tonumber(fields[7]) or 0,
		refs = one_line(fields[8]),
		subject = one_line(fields[9]),
		body = body,
	}
end

---@param cb fun(c: DVInfoCommit|nil)
local function get_commit(root, rev, cb)
	if not rev or rev == "" then
		return cb(nil)
	end
	git.run(root, { "log", "-1", COMMIT_FMT, "--end-of-options", rev, "--" }, {}, function(res)
		cb(res.code == 0 and M.parse_commit(res.stdout) or nil)
	end)
end

--- Run named async tasks in parallel; `done(results)` when all finished.
local function parallel(tasks, done)
	local results, left = {}, 0
	for _ in pairs(tasks) do
		left = left + 1
	end
	if left == 0 then
		return done(results)
	end
	for name, fn in pairs(tasks) do
		fn(function(v)
			results[name] = v
			left = left - 1
			if left == 0 then
				done(results)
			end
		end)
	end
end

local function read_file(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local s = f:read("*a")
	f:close()
	return s
end

local function exists(path)
	return uv.fs_stat(path) ~= nil
end

local function first_line(s)
	return s and vim.trim((s:match("^[^\n]*")) or "") or nil
end

local function git_dir(root, cb)
	git.run(root, { "rev-parse", "--absolute-git-dir" }, {}, function(res)
		cb(res.code == 0 and vim.trim(res.stdout) or nil)
	end)
end

local function current_branch(root, cb)
	git.run(root, { "symbolic-ref", "-q", "--short", "HEAD" }, {}, function(res)
		cb(res.code == 0 and one_line(vim.trim(res.stdout)) or nil)
	end)
end

-- Branch (local first, then remote) pointing at a commit, else nil.
local function name_for(root, hash, cb)
	if not hash then
		return cb(nil)
	end
	git.run(root, {
		"for-each-ref",
		"--points-at=" .. hash,
		"--format=%(refname:short)",
		"refs/heads",
		"refs/remotes",
	}, {}, function(res)
		local name = res.code == 0 and first_line(res.stdout) or ""
		cb(name ~= "" and one_line(name) or nil)
	end)
end

--- Parse `git status --porcelain=v2 --branch -z`.
function M.parse_status(out)
	local st = { staged = 0, unstaged = 0, untracked = 0, conflicted = 0 }
	local tok = vim.split(out, "\0", { plain = true })
	local i = 1
	while i <= #tok do
		local t = tok[i]
		local c = t:sub(1, 2)
		if c == "# " then
			local key, val = t:match("^# (%S+) (.*)$")
			if key == "branch.oid" then
				st.oid = val
			elseif key == "branch.head" then
				st.head = one_line(val)
			elseif key == "branch.upstream" then
				st.upstream = one_line(val)
			elseif key == "branch.ab" then
				local a, b = val:match("^%+(%d+) %-(%d+)$")
				st.ahead, st.behind = tonumber(a), tonumber(b)
			end
		elseif c == "1 " or c == "2 " then
			local x, y = t:sub(3, 3), t:sub(4, 4)
			if x ~= "." then
				st.staged = st.staged + 1
			end
			if y ~= "." then
				st.unstaged = st.unstaged + 1
			end
			if c == "2 " then
				i = i + 1 -- original path follows
			end
		elseif c == "u " then
			st.conflicted = st.conflicted + 1
		elseif c == "? " then
			st.untracked = st.untracked + 1
		end
		i = i + 1
	end
	return st
end

--- Operation in progress, read-only from the git dir.
function M.read_operation(gd)
	local function f(rel)
		return gd .. "/" .. rel
	end
	local function num(rel)
		return tonumber(vim.trim(read_file(f(rel)) or ""))
	end
	local function head_name(rel)
		local s = vim.trim(read_file(f(rel)) or "")
		return s ~= "" and (s:gsub("^refs/heads/", "")) or nil
	end
	local op = {}
	if exists(f("MERGE_HEAD")) then
		op.kind = "merge"
		op.incoming = first_line(read_file(f("MERGE_HEAD")))
		local msg = first_line(read_file(f("MERGE_MSG")) or "")
		op.incoming_name = msg and (msg:match("^Merge branch '([^']+)'") or msg:match("^Merge remote%-tracking branch '([^']+)'")
			or msg:match("^Merge tag '([^']+)'") or msg:match("^Merge commit '([^']+)'"))
	elseif exists(f("rebase-merge")) then
		op.kind = "rebase"
		op.incoming = first_line(read_file(f("REBASE_HEAD")) or read_file(f("rebase-merge/stopped-sha")))
		op.branch = head_name("rebase-merge/head-name")
		op.onto = first_line(read_file(f("rebase-merge/onto")))
		op.step, op.total = num("rebase-merge/msgnum"), num("rebase-merge/end")
	elseif exists(f("rebase-apply")) then
		if exists(f("rebase-apply/applying")) then
			op.kind = "am"
			op.step, op.total = num("rebase-apply/next"), num("rebase-apply/last")
			local info = read_file(f("rebase-apply/info")) or ""
			op.am = {
				author = info:match("Author: ([^\n]*)"),
				subject = info:match("Subject: ([^\n]*)"),
				date = info:match("Date: ([^\n]*)"),
				msg = read_file(f("rebase-apply/msg")),
			}
		else
			op.kind = "rebase"
			op.incoming = first_line(read_file(f("REBASE_HEAD")) or read_file(f("rebase-apply/original-commit")))
			op.branch = head_name("rebase-apply/head-name")
			op.onto = first_line(read_file(f("rebase-apply/onto")))
			op.step, op.total = num("rebase-apply/next"), num("rebase-apply/last")
		end
	elseif exists(f("CHERRY_PICK_HEAD")) then
		op.kind = "cherry-pick"
		op.incoming = first_line(read_file(f("CHERRY_PICK_HEAD")))
		local todo = read_file(f("sequencer/todo"))
		if todo then
			local n = 0
			for line in todo:gmatch("[^\n]+") do
				if not line:match("^%s*#") and line:match("%S") then
					n = n + 1
				end
			end
			op.remaining = n
		end
	elseif exists(f("REVERT_HEAD")) then
		op.kind = "revert"
		op.incoming = first_line(read_file(f("REVERT_HEAD")))
	end
	if op.incoming == "" then
		op.incoming = nil
	end
	if op.incoming and not op.incoming:match("^%x+$") then
		op.incoming = nil
	end
	if op.onto and not op.onto:match("^%x+$") then
		op.onto = nil
	end
	op.bisect = exists(f("BISECT_LOG"))
	return op
end

----------------------------------------------------------------------------------------
-- Document model
----------------------------------------------------------------------------------------

local Doc = {}
Doc.__index = Doc

local function new_doc(width)
	return setmetatable({ lines = {}, hls = {}, sections = {}, bodies = {}, width = width }, Doc)
end

--- Append a line made of { text, group? } segments; returns its 0-based row.
function Doc:add(segs, line_group)
	if type(segs) == "string" then
		segs = { { segs, line_group } }
	end
	local row = #self.lines
	local parts, col = {}, 0
	for _, s in ipairs(segs) do
		local text = s[1] or ""
		parts[#parts + 1] = text
		if s[2] and #text > 0 then
			self.hls[#self.hls + 1] = { row, col, col + #text, s[2] }
		end
		col = col + #text
	end
	self.lines[#self.lines + 1] = table.concat(parts)
	return row
end

function Doc:blank()
	return self:add("")
end

function Doc:section(title)
	if #self.lines > 0 and self.lines[#self.lines] ~= "" then
		self:blank()
	end
	local head = "── " .. title .. " "
	local fill = math.max(3, self.width - 1 - api.nvim_strwidth(head))
	local row = self:add(head .. string.rep("─", fill), "DiffViewInfoSection")
	self.sections[#self.sections + 1] = row
	return row
end

function Doc:body(text)
	if not text or text == "" then
		self:add("(no description)", "DiffViewInfoDim")
		return
	end
	local lines = vim.split(text, "\n", { plain = true })
	local start = #self.lines
	for _, l in ipairs(lines) do
		self.lines[#self.lines + 1] = l
	end
	self.bodies[#self.bodies + 1] = { row = start, text = table.concat(lines, "\n"), count = #lines }
end

local function pad(s, w)
	return s .. string.rep(" ", math.max(0, w - api.nvim_strwidth(s)))
end

--- Header lines for one commit.
---@param c DVInfoCommit
---@param o? { extra?: string, note?: string, labelw?: integer, tag?: string, merge_note?: string }
function Doc:commit(label, c, o)
	o = o or {}
	local lw = o.labelw or #label
	local indent = string.rep(" ", lw + 2)
	local first = {
		{ pad(label, lw), "DiffViewInfoLabel" },
		{ "  " },
		{ c.short, "DiffViewInfoHash" },
		{ "  " .. c.subject },
	}
	if o.note then
		first[#first + 1] = { "  " .. o.note, "DiffViewInfoDim" }
	end
	self:add(first)
	local meta = c.author .. " · " .. util.date_line(c.author_time)
	if o.extra then
		meta = meta .. " · " .. o.extra
	end
	self:add({ { indent }, { meta, "DiffViewInfoDim" } })
	if c.committer ~= c.author then
		self:add({
			{ indent },
			{ "Committed by " .. c.committer .. " · " .. util.relative_time(c.committer_time), "DiffViewInfoDim" },
		})
	end
	if c.refs ~= "" then
		self:add({ { indent }, { c.refs, "DiffViewLogBranch" } })
	end
	if o.tag then
		self:add({ { indent }, { o.tag, "DiffViewInfoDim" } })
	end
	if #c.parents > 1 then
		local ps = {}
		for _, p in ipairs(c.parents) do
			ps[#ps + 1] = p:sub(1, #c.short)
		end
		self:add({
			{ indent },
			{ "Merge of " .. table.concat(ps, " + ") .. (o.merge_note or ""), "DiffViewInfoDim" },
		})
	end
end

function Doc:commit_section(c)
	self:section(c.short .. "  " .. c.subject)
	self:body(c.body)
end

----------------------------------------------------------------------------------------
-- Builders per session kind (async; cb(doc) or cb(nil, err))
----------------------------------------------------------------------------------------

local function build_working(ctx, width, cb)
	local root = ctx.root
	parallel({
		status = function(k)
			git.run(root, { "status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all" }, {}, function(res)
				k(res.code == 0 and M.parse_status(res.stdout) or nil)
			end)
		end,
		head = function(k)
			get_commit(root, "HEAD", k)
		end,
		gd = function(k)
			git_dir(root, k)
		end,
	}, function(r)
		local d = new_doc(width)
		local st = r.status or { staged = 0, unstaged = 0, untracked = 0, conflicted = 0 }
		d.sections[1] = d:add("HEAD → Working tree", "DiffViewInfoTitle")
		local initial = st.oid == "(initial)" or not r.head
		if initial then
			d:add("No commits yet on " .. (st.head or "this branch"))
		elseif st.head == "(detached)" or not st.head then
			d:add("detached at " .. r.head.short)
		elseif st.upstream then
			local line = { { st.head, "DiffViewLogBranch" }, { "  " } }
			if st.ahead == nil then
				line[#line + 1] = { st.upstream .. " (gone)", "DiffViewInfoDim" }
			elseif st.ahead == 0 and st.behind == 0 then
				line[#line + 1] = { "up to date with " .. st.upstream }
			else
				line[#line + 1] = { ("↑%d ↓%d %s"):format(st.ahead, st.behind, st.upstream) }
			end
			line[#line + 1] = { "   (as of your last fetch)", "DiffViewInfoDim" }
			d:add(line)
		else
			d:add({ { st.head, "DiffViewLogBranch" }, { "  (no upstream)", "DiffViewInfoDim" } })
		end
		local counts = {}
		if st.staged > 0 then
			counts[#counts + 1] = st.staged .. " staged"
		end
		if st.unstaged > 0 then
			counts[#counts + 1] = st.unstaged .. " unstaged"
		end
		if st.untracked > 0 then
			counts[#counts + 1] = st.untracked .. " untracked"
		end
		if st.conflicted > 0 then
			counts[#counts + 1] = st.conflicted .. " conflicted"
		end
		d:add(#counts > 0 and table.concat(counts, " · ") or "No uncommitted changes")
		if r.gd then
			local op = M.read_operation(r.gd)
			local what = ({
				merge = "Merge in progress",
				rebase = "Rebase in progress",
				am = "git am in progress",
				["cherry-pick"] = "Cherry-pick in progress",
				revert = "Revert in progress",
			})[op.kind or ""]
			if what then
				d:add(what, "DiffViewStatusConflict")
			end
			if op.bisect then
				d:add("Bisect in progress", "DiffViewStatusConflict")
			end
		end
		if not initial then
			d:commit("HEAD", r.head)
			d:commit_section(r.head)
		end
		cb(d)
	end)
end

-- Two commits: new (right) and old (left). Used by :dnow and :dcmp.
local function two_commits(d, new, old, o)
	local lw = 3
	d:commit("new", new, { labelw = lw, tag = o.new_tag, merge_note = "  (old side = first parent)" })
	if old then
		d:commit("old", old, { labelw = lw, tag = o.old_tag })
	elseif o.old_missing then
		d:add({ { pad("old", lw), "DiffViewInfoLabel" }, { "  " .. o.old_missing, "DiffViewInfoDim" } })
	end
end

-- :dnow (HEAD) and :dsingle (one commit): the commit against its first parent.
local function build_now(ctx, width, cb)
	local root = ctx.root
	local c = ctx.comparison or {}
	local rev, name = "HEAD", "HEAD"
	if c.mode == "single" and c.b_rev then
		rev, name = c.b_rev, c.label or c.b_rev:sub(1, 7)
	end
	get_commit(root, rev, function(new)
		if not new then
			return cb(nil, "No commits yet")
		end
		local parent = new.parents[1]
		get_commit(root, parent, function(old)
			local d = new_doc(width)
			d.sections[1] = d:add(parent and (name .. "~1 → " .. name) or (name .. " (first commit)"), "DiffViewInfoTitle")
			local missing = parent and not old and "parent not available (shallow clone)" or nil
			two_commits(d, new, old, { old_missing = missing })
			d:commit_section(new)
			if old then
				d:commit_section(old)
			end
			cb(d)
		end)
	end)
end

local function tag_subject(root, name, cb)
	if not name or name == "" or name:find("[%s%z]") then
		return cb(nil)
	end
	git.run(root, {
		"for-each-ref",
		"--count=1",
		"--format=%(objecttype)%00%(contents:subject)",
		"refs/tags/" .. name,
	}, {}, function(res)
		if res.code ~= 0 then
			return cb(nil)
		end
		local kind, subject = res.stdout:match("^(%a+)%z([^\n]*)")
		if kind == "tag" then
			return cb(("tag %s: %s"):format(one_line(name), one_line(subject)))
		end
		cb(nil)
	end)
end

local LIST_FMT = "--format=%h%x1f%s%x1f%an%x1f%at"

local function commit_list(root, range, cb)
	git.run(root, { "log", "-z", "--max-count=" .. LIST_CAP, LIST_FMT, "--end-of-options", range, "--" }, {}, function(res)
		local out = {}
		if res.code == 0 then
			for rec in res.stdout:gmatch("[^%z]+") do
				local h, s, a, t = rec:match("^\n?([^\31]*)\31([^\31]*)\31([^\31]*)\31(%d*)")
				if h then
					out[#out + 1] = { short = h, subject = one_line(s), author = one_line(a), time = tonumber(t) or 0 }
				end
			end
		end
		cb(out)
	end)
end

local function build_cmp(ctx, width, cb)
	local root, a, b = ctx.root, ctx.comparison.a, ctx.comparison.b
	parallel({
		new = function(k)
			get_commit(root, b, k)
		end,
		old = function(k)
			get_commit(root, a, k)
		end,
		new_tag = function(k)
			tag_subject(root, b, k)
		end,
		old_tag = function(k)
			tag_subject(root, a, k)
		end,
	}, function(r)
		if not r.new or not r.old then
			return cb(nil, "Cannot resolve " .. one_line(not r.new and b or a))
		end
		local na, nb = one_line(a), one_line(b)
		local d = new_doc(width)
		d.sections[1] = d:add(na .. " → " .. nb, "DiffViewInfoTitle")
		if r.new.hash == r.old.hash then
			d:add("Both sides are the same commit", "DiffViewInfoDim")
			d:commit("commit", r.new, { tag = r.new_tag or r.old_tag })
			d:commit_section(r.new)
			return cb(d)
		end
		local A, B = r.old.hash, r.new.hash
		parallel({
			counts = function(k)
				git.run(root, { "rev-list", "--left-right", "--count", A .. "..." .. B }, {}, function(res)
					local l, rr = res.stdout:match("(%d+)%s+(%d+)")
					k(l and { left = tonumber(l), right = tonumber(rr) } or nil)
				end)
			end,
			base = function(k)
				git.run(root, { "merge-base", A, B }, {}, function(res)
					local h = res.code == 0 and vim.trim(res.stdout) or ""
					k(h:match("^%x+$") and h or nil)
				end)
			end,
			only_new = function(k)
				commit_list(root, A .. ".." .. B, k)
			end,
			only_old = function(k)
				commit_list(root, B .. ".." .. A, k)
			end,
		}, function(s)
			local rel = {}
			if s.counts then
				rel[#rel + 1] = ("%s is %d ahead, %d behind %s"):format(nb, s.counts.right, s.counts.left, na)
			end
			rel[#rel + 1] = s.base and ("common ancestor " .. s.base:sub(1, #r.new.short)) or "no common ancestor"
			d:add(table.concat(rel, " · "), "DiffViewInfoDim")
			two_commits(d, r.new, r.old, { new_tag = r.new_tag, old_tag = r.old_tag })
			d:commit_section(r.new)
			d:commit_section(r.old)
			d:section("Commits between")
			local function group(list, total, name, side)
				local word = total == 1 and "commit" or "commits"
				d:add(("%d %s only in %s (%s)"):format(total, word, name, side), "DiffViewInfoLabel")
				for _, c in ipairs(list) do
					d:add({
						{ "  " },
						{ c.short, "DiffViewInfoHash" },
						{ "  " .. c.subject },
						{ " · " .. c.author .. ", " .. util.relative_time(c.time), "DiffViewInfoDim" },
					})
				end
				if total > #list then
					d:add(("  … %d more"):format(total - #list), "DiffViewInfoDim")
				end
			end
			local cnt = s.counts or { left = #s.only_old, right = #s.only_new }
			group(s.only_new, cnt.right, nb, "new")
			group(s.only_old, cnt.left, na, "old")
			cb(d)
		end)
	end)
end

local function build_log(ctx, width, cb)
	local root, lc = ctx.root, ctx.commit
	if not lc then
		return cb(nil, "No commit selected")
	end
	parallel({
		this = function(k)
			get_commit(root, lc.hash, k)
		end,
		prev = function(k)
			get_commit(root, lc.prev and lc.prev.hash, k)
		end,
	}, function(r)
		if not r.this then
			return cb(nil, "Commit not available")
		end
		local d = new_doc(width)
		d.sections[1] = d:add(one_line(lc.path or ""), "DiffViewInfoTitle")
		local lw = 4
		d:commit("this", r.this, { labelw = lw, merge_note = "  (old side = first parent)" })
		if r.prev then
			local was
			local prev_path = lc.prev and lc.prev.path
			if prev_path and prev_path ~= lc.path then
				was = "was " .. one_line(prev_path)
			elseif lc.old_path and lc.old_path ~= lc.path then
				was = "was " .. one_line(lc.old_path)
			end
			d:commit("prev", r.prev, { labelw = lw, extra = was })
		end
		d:commit_section(r.this)
		if r.prev then
			d:commit_section(r.prev)
		end
		cb(d)
	end)
end

-- Labels of the first conflict block found in the conflicted files (stash / unknown).
local function marker_labels(ctx)
	local conflict = require("diff_view.conflict")
	for _, e in ipairs(ctx.conflict_files or {}) do
		local path = e.path and (ctx.root .. "/" .. e.path)
		local lines
		local buf = path and vim.fn.bufnr(path) or -1
		if buf > 0 and api.nvim_buf_is_loaded(buf) then
			lines = api.nvim_buf_get_lines(buf, 0, -1, false)
		elseif path then
			local s = read_file(path)
			lines = s and vim.split(s, "\n", { plain = true }) or nil
		end
		local blocks = lines and conflict.parse(lines) or {}
		if blocks[1] then
			return one_line(blocks[1].ours_label), one_line(blocks[1].theirs_label)
		end
	end
end

local function build_conflict(ctx, width, cb)
	local root = ctx.root
	local single = ctx.view == "single"
	local theirs_where = single and "(theirs, blue)" or "(theirs, right pane)"
	local ours_where = single and "(ours, green)" or "(ours, left pane)"
	git_dir(root, function(gd)
		local op = gd and M.read_operation(gd) or {}
		parallel({
			branch = function(k)
				current_branch(root, k)
			end,
			incoming = function(k)
				get_commit(root, op.incoming, k)
			end,
			onto = function(k)
				get_commit(root, "HEAD", k)
			end,
			onto_name = function(k)
				name_for(root, op.onto, k)
			end,
		}, function(r)
			local function base_rev(k)
				if op.kind == "merge" and r.incoming and r.onto then
					git.run(root, { "merge-base", r.onto.hash, r.incoming.hash }, {}, function(res)
						local h = res.code == 0 and vim.trim(res.stdout) or ""
						get_commit(root, h:match("^%x+$") and h or nil, k)
					end)
				elseif (op.kind == "rebase" or op.kind == "cherry-pick") and r.incoming then
					get_commit(root, r.incoming.parents[1], k)
				elseif op.kind == "revert" and r.incoming then
					k(r.incoming)
				else
					k(nil)
				end
			end
			base_rev(function(base)
				local d = new_doc(width)
				local branch = r.branch or "HEAD"
				local title
				local incoming = r.incoming
				if op.kind == "merge" then
					local name = op.incoming_name and one_line(op.incoming_name) or (incoming and incoming.short) or "?"
					title = ("Merging %s into %s"):format(name, branch)
				elseif op.kind == "rebase" then
					local onto = r.onto_name or (op.onto and op.onto:sub(1, 7)) or "?"
					title = ("Rebasing %s onto %s"):format(op.branch and one_line(op.branch) or "HEAD", onto)
					if op.step and op.total then
						title = title .. (" · step %d of %d"):format(op.step, op.total)
					end
				elseif op.kind == "cherry-pick" then
					title = "Cherry-picking " .. (incoming and incoming.short or "?")
					if op.remaining and op.remaining > 0 then
						title = title .. (" (%d remaining)"):format(op.remaining)
					end
				elseif op.kind == "revert" then
					title = "Reverting " .. (incoming and incoming.short or "?")
				elseif op.kind == "am" then
					title = "Applying patch"
					if op.step and op.total then
						title = title .. (" %d of %d"):format(op.step, op.total)
					end
				else
					local ours_l, theirs_l = marker_labels(ctx)
					if theirs_l == "Stashed changes" then
						op.kind = "stash"
						title = "Applying a stash"
					else
						op.kind = "unknown"
						title = (ours_l and theirs_l and ours_l ~= "" and theirs_l ~= "")
								and ("Conflict between %s and %s"):format(ours_l, theirs_l)
							or "Conflict"
					end
				end
				d.sections[1] = d:add(title, "DiffViewInfoTitle")
				local lw = 8
				local am_commit
				if op.kind == "am" and op.am then
					am_commit = {
						hash = "",
						short = "patch",
						parents = {},
						author = one_line(op.am.author or "?"),
						author_time = 0,
						committer = one_line(op.am.author or "?"),
						committer_time = 0,
						refs = "",
						subject = one_line(op.am.subject or ""),
						body = util.sanitize(op.am.msg or ""):gsub("%s+$", ""),
					}
					d:add({
						{ pad("incoming", lw), "DiffViewInfoLabel" },
						{ "  " .. am_commit.subject },
						{ "  " .. theirs_where, "DiffViewInfoDim" },
					})
					d:add({
						{ string.rep(" ", lw + 2) },
						{ am_commit.author .. (op.am.date and (" · " .. one_line(op.am.date)) or ""), "DiffViewInfoDim" },
					})
				elseif incoming and (op.kind ~= "stash" and op.kind ~= "unknown") then
					d:commit("incoming", incoming, { labelw = lw, note = theirs_where })
				end
				if r.onto then
					d:commit("onto", r.onto, { labelw = lw, note = ours_where })
				end
				if base then
					d:add({
						{ pad("base", lw), "DiffViewInfoLabel" },
						{ "  " },
						{ base.short, "DiffViewInfoHash" },
						{ "  " .. base.subject },
					})
				end
				if am_commit then
					d:section("patch  " .. am_commit.subject)
					d:body(am_commit.body)
				elseif incoming and op.kind ~= "stash" and op.kind ~= "unknown" then
					d:commit_section(incoming)
				end
				if r.onto then
					d:commit_section(r.onto)
				end
				cb(d)
			end)
		end)
	end)
end

----------------------------------------------------------------------------------------
-- Markdown highlighting of bodies (per-body string parser; tables untouched)
----------------------------------------------------------------------------------------

local table_query
local function highlight_body(buf, body)
	if body.count > MD_MAX_LINES then
		return
	end
	local ok, parser = pcall(vim.treesitter.get_string_parser, body.text, "markdown")
	if not ok or not parser then
		return
	end
	if not pcall(parser.parse, parser, true) then
		return
	end
	-- rows covered by tables: shown exactly as written, no colours
	local skip = {}
	if not table_query then
		local okq, q = pcall(vim.treesitter.query.parse, "markdown", "(pipe_table) @t")
		table_query = okq and q or false
	end
	if table_query then
		for _, tree in ipairs(parser:trees()) do
			for _, node in table_query:iter_captures(tree:root(), body.text, 0, -1) do
				local sr, _, er, ec = node:range()
				if ec == 0 and er > sr then
					er = er - 1
				end
				for r = sr, er do
					skip[r] = true
				end
			end
		end
	end
	local nlines = body.count
	parser:for_each_tree(function(tree, ltree)
		local lang = ltree:lang()
		local okq, query = pcall(vim.treesitter.query.get, lang, "highlights")
		if not okq or not query then
			return
		end
		for id, node in query:iter_captures(tree:root(), body.text, 0, -1) do
			local name = query.captures[id]
			if name and name:sub(1, 1) ~= "_" and name ~= "spell" and name ~= "nospell" and name ~= "conceal" then
				local sr, sc, er, ec = node:range()
				if not skip[sr] and sr < nlines then
					if er >= nlines then
						er, ec = nlines - 1, #(api.nvim_buf_get_lines(buf, body.row + nlines - 1, body.row + nlines, false)[1] or "")
					end
					pcall(api.nvim_buf_set_extmark, buf, ns, body.row + sr, sc, {
						end_row = body.row + er,
						end_col = ec,
						hl_group = "@" .. name .. "." .. lang,
						priority = 100,
						strict = false,
					})
				end
			end
		end
	end)
end

----------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------

local EDIT_N = { "i", "a", "o", "I", "A", "O", "c", "C", "s", "S", "x", "X", "d", "D", "p", "P", "r", "R", "J", "u", "U",
	"<C-r>", ">", "<", "=", "~", "gu", "gU", "g~", "gJ", "gp", "gP", ".", "<Del>", "<Insert>" }
local EDIT_X = { "c", "C", "s", "S", "x", "X", "d", "D", "p", "P", "r", "R", "J", "u", "U", "~", ">", "<", "=", "I", "A",
	"gu", "gU", "g~", "gJ", "<Del>" }

local function jump(dir)
	if not state or not api.nvim_win_is_valid(state.win) then
		return
	end
	local row = api.nvim_win_get_cursor(state.win)[1] - 1
	local target
	if dir > 0 then
		for _, s in ipairs(state.sections) do
			if s > row then
				target = s
				break
			end
		end
	else
		for i = #state.sections, 1, -1 do
			if state.sections[i] < row then
				target = state.sections[i]
				break
			end
		end
	end
	if not target then
		util.notify("No more sections")
		return
	end
	api.nvim_win_set_cursor(state.win, { target + 1, 0 })
	api.nvim_win_call(state.win, function()
		vim.cmd("normal! zt")
	end)
end

local function show(d, anchor, kind)
	local buf = util.scratch("dinfo")
	util.set_lines(buf, d.lines)
	for _, h in ipairs(d.hls) do
		pcall(api.nvim_buf_set_extmark, buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4], priority = 90 })
	end
	for _, body in ipairs(d.bodies) do
		pcall(highlight_body, buf, body)
	end
	local aw, ah = api.nvim_win_get_width(anchor), api.nvim_win_get_height(anchor)
	local width = d.width
	local height = math.max(1, math.min(#d.lines, ah - 4))
	local win = api.nvim_open_win(buf, true, {
		relative = "win",
		win = anchor,
		width = width,
		height = height,
		row = math.max(0, math.floor((ah - height) / 2) - 1),
		col = math.max(0, math.floor((aw - width) / 2) - 1),
		border = "rounded",
		title = " Commit info ",
		title_pos = "center",
		style = "minimal",
		zindex = 60,
	})
	local wo = vim.wo[win]
	wo.wrap = true
	wo.linebreak = true
	wo.breakindent = true
	wo.list = false
	wo.conceallevel = 0
	wo.spell = false
	wo.cursorline = false
	wo.scrolloff = 0
	-- fit the height to the wrapped text
	local okh, th = pcall(api.nvim_win_text_height, win, {})
	if okh and th and th.all then
		height = math.max(1, math.min(th.all, ah - 4))
		api.nvim_win_set_config(win, {
			relative = "win",
			win = anchor,
			height = height,
			width = width,
			row = math.max(0, math.floor((ah - height) / 2) - 1),
			col = math.max(0, math.floor((aw - width) / 2) - 1),
		})
	end
	local map = function(modes, lhs, rhs, desc)
		vim.keymap.set(modes, lhs, rhs, { buffer = buf, nowait = true, silent = true, desc = desc })
	end
	for _, k in ipairs(EDIT_N) do
		map("n", k, "<Nop>")
	end
	for _, k in ipairs(EDIT_X) do
		map("x", k, "<Nop>")
	end
	-- PencilSoft-style motions: move by screen line
	for lhs, rhs in pairs({ j = "gj", k = "gk", ["<Down>"] = "gj", ["<Up>"] = "gk", ["0"] = "g0", ["$"] = "g$" }) do
		map({ "n", "x" }, lhs, rhs)
	end
	map("n", "q", M.close, "Close commit info")
	map("n", "<Esc>", M.close, "Close commit info")
	map("n", "<leader>j", function()
		jump(1)
	end, "Next section")
	map("n", "<leader>k", function()
		jump(-1)
	end, "Previous section")
	local group = api.nvim_create_augroup("diff_view_info", { clear = true })
	api.nvim_create_autocmd("WinLeave", {
		group = group,
		buffer = buf,
		callback = function()
			vim.schedule(M.close)
		end,
	})
	api.nvim_create_autocmd("BufWipeout", {
		group = group,
		buffer = buf,
		callback = function()
			if state and state.buf == buf then
				state = nil
			end
		end,
	})
	state = { win = win, buf = buf, lines = d.lines, sections = d.sections, kind = kind }
end

----------------------------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------------------------

function M.is_open()
	return state ~= nil and api.nvim_win_is_valid(state.win)
end

function M.close()
	token = token + 1
	local s = state
	state = nil
	pcall(api.nvim_del_augroup_by_name, "diff_view_info")
	if s and api.nvim_win_is_valid(s.win) then
		pcall(api.nvim_win_close, s.win, true)
	end
	if s and api.nvim_buf_is_valid(s.buf) then
		pcall(api.nvim_buf_delete, s.buf, { force = true })
	end
end

---@param ctx table see the contract: { kind, root, anchor_win, comparison?, commit?, conflict_files?, view? }
---@param on_ready? fun(ok: boolean)  (tests)
function M.open(ctx, on_ready)
	M.close()
	token = token + 1
	local my = token
	local anchor = (ctx.anchor_win and api.nvim_win_is_valid(ctx.anchor_win)) and ctx.anchor_win
		or api.nvim_get_current_win()
	local width = math.max(20, math.min(api.nvim_win_get_width(anchor) - 4, 100))
	local function done(d, err)
		if my ~= token then
			return
		end
		if not d then
			util.notify(err or "No information", vim.log.levels.WARN)
			if on_ready then
				on_ready(false)
			end
			return
		end
		if not api.nvim_win_is_valid(anchor) then
			anchor = api.nvim_get_current_win()
		end
		show(d, anchor, ctx.kind)
		if on_ready then
			on_ready(true)
		end
	end
	local kind = ctx.kind or "commit"
	if kind == "log" then
		build_log(ctx, width, done)
	elseif kind == "conflict" then
		build_conflict(ctx, width, done)
	else
		local mode = ctx.comparison and ctx.comparison.mode or "working"
		if mode == "now" or mode == "single" then
			build_now(ctx, width, done)
		elseif mode == "cmp" then
			build_cmp(ctx, width, done)
		else
			build_working(ctx, width, done)
		end
	end
end

--- :dinfo — open, or close when open.
function M.toggle(ctx, on_ready)
	if M.is_open() then
		M.close()
		return
	end
	M.open(ctx, on_ready)
end

--- Internal state (tests).
function M._state()
	return state
end

M._ns = ns

return M

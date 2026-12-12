-- What the bar marks for a buffer (specs/marks.md): diagnostics, git changes (from
-- gitsigns, when loaded), search matches while they are highlighted. The cursor is per
-- window (init.lua). Results are per buffer and versioned, so windows recompute their
-- positions only when something changed.
local api = vim.api

local M = {}

-- buf -> { version, diag = { {lnum, kind} }, git = { {first, last, kind} },
--          search = { lnum... }, search_key, scan = { ... } (a search in progress) }
local per_buf = {}

local SEVERITY_KIND = { "error", "warn", "info" } -- hints: none

local function state(buf)
	local s = per_buf[buf]
	if not s then
		s = { version = 0, diag = {}, git = {}, search = {} }
		per_buf[buf] = s
	end
	return s
end

function M.get(buf)
	return state(buf)
end

function M.forget(buf)
	local s = per_buf[buf]
	if s and s.scan then
		s.scan.cancelled = true
	end
	per_buf[buf] = nil
end

local function bump(s)
	s.version = s.version + 1
end

--- Diagnostics: one mark per line and severity (an error and a warning on one line
--- both show, the error painted over), as VS Code; hints get none (VS Code's ruler
--- gives them no colour).
function M.update_diagnostics(buf)
	local s = state(buf)
	local seen = {}
	local out = {}
	for _, d in ipairs(vim.diagnostic.get(buf)) do
		local l = d.lnum + 1
		local kind = SEVERITY_KIND[d.severity or 4]
		local key = l * 4 + (d.severity or 4)
		if kind and not seen[key] then
			seen[key] = true
			out[#out + 1] = { l, kind }
		end
	end
	table.sort(out, function(a, b)
		return a[1] < b[1]
	end)
	s.diag = out
	bump(s)
end

--- Git changes from gitsigns' hunks (nothing when gitsigns is not loaded).
function M.update_git(buf)
	local s = state(buf)
	local out = {}
	local gs = package.loaded["gitsigns"]
	local ok, hunks = false, nil
	if gs and gs.get_hunks then
		ok, hunks = pcall(gs.get_hunks, buf)
	end
	for _, h in ipairs(ok and hunks or {}) do
		local a = h.added or {}
		local first = math.max(a.start or 1, 1)
		if h.type == "delete" then
			out[#out + 1] = { first, first, "delete" }
		else
			local n = math.max(a.count or 1, 1)
			out[#out + 1] = { first, first + n - 1, h.type == "add" and "add" or "change" }
		end
	end
	s.git = out
	bump(s)
end

----------------------------------------------------------------------------------------
-- Search: lines matching the last search pattern while 'hlsearch' shows it
----------------------------------------------------------------------------------------

--- The pattern as a search would use it: 'ignorecase' / 'smartcase' turned into \c / \C
--- (vim.regex ignores both options).
function M.search_pattern()
	if vim.v.hlsearch ~= 1 or not vim.o.hlsearch then
		return nil
	end
	local pat = vim.fn.getreg("/")
	if pat == "" then
		return nil
	end
	if vim.o.ignorecase then
		local upper = vim.o.smartcase and pat:gsub("\\.", ""):find("%u") ~= nil
		if not upper and not pat:find("\\C", 1, true) then
			pat = "\\c" .. pat
		end
	end
	return pat
end

-- Lines scanned per slice, and slices are spread over the event loop so a huge
-- buffer never blocks typing; matches are capped (beyond that the marks are a blur).
M.SLICE = 4000
M.CAP = 10000

--- Recompute the search marks of `buf` for the current pattern; `done(buf)` when they
--- changed. Lines are matched with vim.regex (C), one slice per event-loop turn.
--- `pattern_only`: only when the pattern (or 'hlsearch') changed, not the text — edits
--- re-scan once typing pauses (init.lua), never per keystroke.
function M.update_search(buf, done, pattern_only)
	local s = state(buf)
	local pat = M.search_pattern()
	if pattern_only and pat == s.search_pat and (pat == nil or s.search_key ~= nil) then
		return
	end
	local key = pat and (pat .. "\0" .. api.nvim_buf_get_changedtick(buf)) or nil
	if key == s.search_key then
		return
	end
	s.search_pat = pat
	if s.scan then
		s.scan.cancelled = true
		s.scan = nil
	end
	s.search_key = key
	if not pat then
		if #s.search > 0 then
			s.search = {}
			bump(s)
			done(buf)
		end
		return
	end
	local ok, re = pcall(vim.regex, pat)
	if not ok then
		s.search = {}
		bump(s)
		return done(buf)
	end
	local scan = { found = {}, next = 0, key = key }
	s.scan = scan
	local function step()
		if scan.cancelled or not api.nvim_buf_is_valid(buf) or per_buf[buf] ~= s then
			return
		end
		local n = api.nvim_buf_line_count(buf)
		local last = math.min(scan.next + M.SLICE, n)
		local found = scan.found
		for row = scan.next, last - 1 do
			if re:match_line(buf, row) then
				found[#found + 1] = row + 1
				if #found >= M.CAP then
					last = n
					break
				end
			end
		end
		scan.next = last
		if last < n then
			return vim.schedule(step)
		end
		s.scan = nil
		s.search = found
		bump(s)
		done(buf)
	end
	step()
end

--- Sorted distinct lines any mark of `s` needs a position for (plus `extra`).
function M.lines(s, extra)
	local seen, out = {}, {}
	local function add(l)
		if l and not seen[l] then
			seen[l] = true
			out[#out + 1] = l
		end
	end
	for _, d in ipairs(s.diag) do
		add(d[1])
	end
	for _, g in ipairs(s.git) do
		add(g[1])
		add(g[2] + 1) -- the bottom edge of the range
	end
	for _, l in ipairs(s.search) do
		add(l) -- one line tall: no bottom edge needed
	end
	for _, l in ipairs(extra or {}) do
		add(l)
	end
	table.sort(out)
	return out
end

M._per_buf = per_buf

return M

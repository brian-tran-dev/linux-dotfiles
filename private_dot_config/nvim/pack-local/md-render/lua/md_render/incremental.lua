-- Incremental re-scan: re-classify only the edited part of the buffer and splice the
-- result into the previous scan (see specs/performance.md).
--
-- State the line scanner (scan.lua / rust/src/scan.rs) carries from row to row:
--   * front matter: decided once, at row 0, by searching the whole document for the
--     first closing line;
--   * an open fence (character and length) until its closing line;
--   * in_table / callout_type: body rows continue a table and quote lines continue a
--     callout until a blank line, a heading or a fence;
--   * one row of look-ahead: a pipe line is a table header only if the next line is a
--     delimiter row.
-- Lists, headings, rules and setext text carry nothing.
--
-- "Reset rows" leave the scanner in its initial state and are classified without
-- looking at the next line:
--   * a heading or a closing fence;
--   * a NONE / LIST / CHECKBOX / HR row (so not inside a fence, quote or table) whose
--     line has no unescaped `|`: it ends a table and a callout, and only pipe lines look
--     at the next line (blank lines are the common case);
--   * the last front matter line.
-- After a fence opening or body line the state is "inside the fence opened at row o",
-- which scanning row o's text recreates.
--
-- So the slice to re-scan starts after the nearest such row above the edit, and ends at
-- the first row at/after the edit where the new and the old scan are in the same state
-- (both reset, or both inside the same unchanged fence opener); everything after that
-- row is old text with old, still valid, classification.
local scan = require("md_render.scan")
local K = scan.K
local api = vim.api

local M = {}

local PLAIN = { [K.NONE] = true, [K.LIST] = true, [K.CHECKBOX] = true, [K.HR] = true }

--- Is a row of kind `k` with text `line` a reset row (see above)?
local function resets(k, line)
	if k == K.HEADING or k == K.FENCE_CLOSE then
		return true
	end
	return PLAIN[k] == true and not scan.has_pipe(line)
end

--- Record one on_lines change ([first, last) replaced by [first, new_last)) in st.dirty:
--- a single row range in current-buffer coordinates plus the total line delta since the
--- last scan. Rows before `s` are untouched; current row r >= `e` is old row r - delta.
function M.mark(st, first, last, new_last)
	local d = st.dirty
	if d == "full" then
		return
	end
	local delta = new_last - last
	if not d then
		st.dirty = { s = first, e = new_last, delta = delta }
		return
	end
	-- map the previous end into post-change coordinates
	local e = d.e
	if e >= last then
		e = e + delta
	elseif e > first then
		e = new_last
	end
	if first < d.s then
		d.s = first
	end
	d.e = math.max(e, new_last)
	d.delta = d.delta + delta
end

--- Reads unchanged buffer rows above an edit in chunks (walking up row by row).
local function line_reader(buf)
	local lo, chunk = 0, nil
	return function(row)
		if not chunk or row < lo or row >= lo + #chunk then
			lo = math.max(0, row - 63)
			chunk = api.nvim_buf_get_lines(buf, lo, row + 1, false)
		end
		return chunk[row - lo + 1]
	end
end

--- Re-scan the dirty part of `buf` and splice it into st.info.
--- Returns s, stop: rows [s, stop) (current coordinates) got new classifications; rows
--- before s are unchanged, current row r >= stop is old row r - delta. Returns nil (and
--- leaves st untouched) when a full re-scan is needed instead.
---@param scan_fn fun(lines: string[]): integer[] backend scanner
function M.apply(buf, st, scan_fn)
	local d = st.dirty
	if type(d) ~= "table" then
		return nil
	end
	local info, n_old = st.info, st.n
	local n = api.nvim_buf_line_count(buf)
	local ds, de, delta = d.s, d.e, d.delta
	if not n_old or n ~= n_old + delta or ds < 0 or ds > de or de > n or #info ~= n_old * 4 then
		return nil -- inconsistent bookkeeping: start over
	end
	if (de - ds) * 2 > n then
		return nil -- most of the buffer changed: a full scan is as cheap
	end
	local get = line_reader(buf)

	-- 1. Restart point: the slice starts after row b, whose scanner state we can recreate
	--    with `prefix` (scanned first, its result dropped). b = -1: document start.
	local prefix, open_row
	local b = ds - 1
	while b >= 0 do
		local k = info[b * 4 + 1]
		if k == K.HEADING or k == K.FENCE_CLOSE or (PLAIN[k] and resets(k, get(b))) then
			-- A blank line as prefix starts the scanner in its initial state and can never be
			-- taken for front matter (which the scanner only looks for on its first line).
			prefix = ""
			break
		elseif k == K.FENCE_OPEN or k == K.FENCE_BODY then
			local o = b
			while o >= 0 and info[o * 4 + 1] == K.FENCE_BODY do
				o = o - 1
			end
			if o < 0 or info[o * 4 + 1] ~= K.FENCE_OPEN then
				return nil
			end
			prefix, open_row = get(o), o
			break
		elseif k == K.FRONT then
			if info[(b + 1) * 4 + 1] ~= K.FRONT then
				prefix = "" -- last front matter line: unchanged (it is above the edit)
			else
				b = -1 -- inside front matter: only a scan from the top knows where it ends
			end
			break
		elseif k == nil then
			return nil
		end
		b = b - 1
	end
	local s = b + 1

	-- 2. Front matter is found by a whole-document search from row 0, which a slice
	--    cannot do: scan everything when it may have changed.
	local fopen = scan.front_open(api.nvim_buf_get_lines(buf, 0, 1, false)[1] or "")
	if fopen then
		if s == 0 then
			return nil
		end
		if info[1] ~= K.FRONT then
			-- no closing line so far; one added anywhere turns rows 0..it into front matter
			for _, l in ipairs(api.nvim_buf_get_lines(buf, ds, de, false)) do
				if scan.front_close(l, fopen) then
					return nil
				end
			end
		end
	end

	-- 3. Scan a slice and look for the convergence row; grow the slice when not found.
	local stop = math.min(n, math.max(de + 32, s + 64))
	while true do
		local lines = api.nvim_buf_get_lines(buf, s, stop, false)
		local off = 0
		if prefix then
			table.insert(lines, 1, prefix)
			off = 1
		end
		local out = scan_fn(lines)
		if #out ~= #lines * 4 then
			return nil
		end

		local conv
		local new_open = open_row -- fence opener (current coordinates) after row r, or nil
		local old_open -- the same for the old scan, valid for the previous old row
		local old_prev -- old row old_open belongs to
		for r = s, stop - 1 do
			local j = (r - s + off) * 4
			local k = out[j + 1]
			-- new state after r: "reset", "fence" (inside new_open) or nil (anything else)
			local new_state
			if k == K.FENCE_OPEN then
				new_open, new_state = r, "fence"
			elseif k == K.FENCE_BODY then
				new_state = new_open and "fence" or nil
			else
				new_open = nil
				if resets(k, lines[r - s + off + 1]) then
					new_state = "reset"
				end
			end
			if r >= de then
				-- the old row with the same text
				local x = r - delta
				local ko = info[x * 4 + 1]
				local oo
				if ko == K.FENCE_OPEN then
					oo = x
				elseif ko == K.FENCE_BODY then
					if old_prev == x - 1 and old_open then
						oo = old_open
					else
						local o = x - 1
						while o >= 0 and info[o * 4 + 1] == K.FENCE_BODY do
							o = o - 1
						end
						oo = (o >= 0 and info[o * 4 + 1] == K.FENCE_OPEN) and o or nil
					end
				end
				old_open, old_prev = oo, x
				if new_state == "reset" then
					if resets(ko, lines[r - s + off + 1]) then
						conv = r
						break
					end
				elseif new_state == "fence" and oo then
					-- same opener row, unchanged by the edit -> same fence character and length
					if (new_open < ds and oo == new_open) or (new_open >= de and oo == new_open - delta) then
						conv = r
						break
					end
				end
			end
		end

		if conv or stop == n then
			local last = conv or (n - 1) -- last row taken from the slice
			-- 4. Splice: old[0, s) + slice[s, last] + old[last - delta + 1, n_old).
			local tail = last - delta + 1
			if delta ~= 0 and tail < n_old then
				table.move(info, tail * 4 + 1, n_old * 4, (last + 1) * 4 + 1)
			end
			for row = s, last do
				local src, dst = (row - s + off) * 4, row * 4
				info[dst + 1], info[dst + 2], info[dst + 3], info[dst + 4] =
					out[src + 1], out[src + 2], out[src + 3], out[src + 4]
			end
			for idx = n * 4 + 1, n_old * 4 do
				info[idx] = nil
			end
			st.n = n
			return s, last + 1
		end
		if (stop - s) * 2 > n then
			return nil -- the change reaches far (e.g. an unclosed fence): scan everything
		end
		stop = math.min(n, s + 2 * (stop - s))
	end
end

return M

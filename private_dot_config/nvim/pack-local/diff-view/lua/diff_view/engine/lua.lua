-- Pure-Lua diff backend (used when the Rust library is missing).
-- Line diff: Neovim's xdiff (vim.text.diff) with histogram + indent heuristic.
-- Pairing and word ranges use the same rules as the Rust engine (shared code in
-- this file is the reference implementation): token similarity scored in permille,
-- DP for blocks up to 64x64, greedy banded pairing above; token diff, character
-- refine for single-token changes, and merging of ranges separated by < 3 bytes.
local M = {}

local diff = (vim.text and vim.text.diff) or vim.diff
local byte, find, sub, concat = string.byte, string.find, string.sub, table.concat

M.PAIR_MIN = 400 -- permille
M.DP_MAX = 64
M.BAND = 8
M.NOISE = 3

--- Tokens of a line: word runs (alnum, '_', bytes >= 0x80), whitespace runs, single
--- punctuation bytes. Returns parallel arrays: 0-based start, exclusive end, kind
--- (1 word, 2 space, 3 punct), and the count.
local function tokenize(s)
	local starts, ends, kinds = {}, {}, {}
	local i, n, k = 1, #s, 0
	while i <= n do
		local c = byte(s, i)
		local j, kind
		if c >= 128 or (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 then
			local _, e = find(s, "^[%w_\128-\255]+", i)
			j, kind = e or i, 1
		elseif c == 32 or c == 9 or c == 13 or c == 11 or c == 12 then
			local _, e = find(s, "^[ \t\r\v\f]+", i)
			j, kind = e or i, 2
		else
			j, kind = i, 3
		end
		k = k + 1
		starts[k], ends[k], kinds[k] = i - 1, j, kind
		i = j + 1
	end
	return starts, ends, kinds, k
end
M.tokenize = tokenize

--- Sorted non-whitespace token ids of a line.
local function sim_ids(s, intern, counter)
	local starts, ends, kinds, n = tokenize(s)
	local ids = {}
	for t = 1, n do
		if kinds[t] ~= 2 then
			local tok = sub(s, starts[t] + 1, ends[t])
			local id = intern[tok]
			if not id then
				counter[1] = counter[1] + 1
				id = counter[1]
				intern[tok] = id
			end
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	return ids
end

--- Similarity in permille: 2000 * shared / (a + b); two empty lists score 1000.
local function score(a, b)
	local na, nb = #a, #b
	if na + nb == 0 then
		return 1000
	end
	local i, j, shared = 1, 1, 0
	while i <= na and j <= nb do
		local x, y = a[i], b[j]
		if x == y then
			shared = shared + 1
			i = i + 1
			j = j + 1
		elseif x < y then
			i = i + 1
		else
			j = j + 1
		end
	end
	return math.floor(2000 * shared / (na + nb))
end
M.score = score

--- In-order pairing of old lines a[1..oc] with new lines b[1..nc] (strings).
--- Returns { {i, j}, ... } (1-based indices into a / b).
local function pair_block(a, b)
	local oc, nc = #a, #b
	local intern, counter = {}, { 0 }
	local ia, ib = {}, {}
	for i = 1, oc do
		ia[i] = sim_ids(a[i], intern, counter)
	end
	for j = 1, nc do
		ib[j] = sim_ids(b[j], intern, counter)
	end
	local out = {}
	if oc <= M.DP_MAX and nc <= M.DP_MAX then
		local s = {}
		local dp = {}
		for i = 0, oc do
			dp[i] = {}
			s[i] = {}
			for j = 0, nc do
				if i == 0 or j == 0 then
					dp[i][j] = 0
				else
					local sc = score(ia[i], ib[j])
					s[i][j] = sc
					local best = dp[i - 1][j]
					if dp[i][j - 1] > best then
						best = dp[i][j - 1]
					end
					if sc >= M.PAIR_MIN and dp[i - 1][j - 1] + sc > best then
						best = dp[i - 1][j - 1] + sc
					end
					dp[i][j] = best
				end
			end
		end
		local i, j = oc, nc
		local rev = {}
		while i > 0 and j > 0 do
			local sc = s[i][j]
			if sc >= M.PAIR_MIN and dp[i][j] == dp[i - 1][j - 1] + sc then
				rev[#rev + 1] = { i, j }
				i, j = i - 1, j - 1
			elseif dp[i][j] == dp[i - 1][j] then
				i = i - 1
			else
				j = j - 1
			end
		end
		for k = #rev, 1, -1 do
			out[#out + 1] = rev[k]
		end
	else
		local last = 0
		for i = 1, oc do
			local c = math.floor((i - 1) * nc / oc) + 1
			local lo = math.max(last + 1, c - M.BAND)
			local hi = math.min(nc, c + M.BAND)
			local best, bj = -1, nil
			for j = lo, hi do
				local sc = score(ia[i], ib[j])
				if sc >= M.PAIR_MIN and sc > best then
					best, bj = sc, j
				end
			end
			if bj then
				out[#out + 1] = { i, bj }
				last = bj
			end
		end
	end
	return out
end
M.pair_block = pair_block

local function is_cont(c)
	return c and c >= 128 and c < 192
end

--- Merge ranges { s, e, s, e, ... } whose gap is < NOISE bytes.
local function merge_noise(r)
	if #r <= 2 then
		return r
	end
	local out = { r[1], r[2] }
	for k = 3, #r, 2 do
		local s, e = r[k], r[k + 1]
		if s - out[#out] < M.NOISE then
			if e > out[#out] then
				out[#out] = e
			end
		else
			out[#out + 1] = s
			out[#out + 1] = e
		end
	end
	return out
end
M.merge_noise = merge_noise

--- Byte ranges that differ between two paired lines.
--- Returns old_ranges, new_ranges ({ s, e, ... }, 0-based, exclusive end).
local function word_ranges(a, b)
	if a == b then
		return {}, {}
	end
	local sa, ea, _, na = tokenize(a)
	local sb, eb, _, nb = tokenize(b)
	if na == 0 or nb == 0 then
		return (na > 0 and { 0, #a } or {}), (nb > 0 and { 0, #b } or {})
	end
	local ta, tb = {}, {}
	for t = 1, na do
		ta[t] = sub(a, sa[t] + 1, ea[t])
	end
	for t = 1, nb do
		tb[t] = sub(b, sb[t] + 1, eb[t])
	end
	local hunks = diff(concat(ta, "\n") .. "\n", concat(tb, "\n") .. "\n", { result_type = "indices" })
	local ro, rn = {}, {}
	for _, h in ipairs(hunks) do
		local hs_a, hc_a, hs_b, hc_b = h[1], h[2], h[3], h[4]
		if hc_a == 1 and hc_b == 1 then
			-- character refine inside a single token on each side
			local as, ae = sa[hs_a], ea[hs_a]
			local bs, be = sb[hs_b], eb[hs_b]
			local la, lb = ae - as, be - bs
			local p = 0
			local lim = math.min(la, lb)
			while p < lim and byte(a, as + p + 1) == byte(b, bs + p + 1) do
				p = p + 1
			end
			while p > 0 and (is_cont(byte(a, as + p + 1)) or is_cont(byte(b, bs + p + 1))) do
				p = p - 1
			end
			local s = 0
			while s < lim - p and byte(a, ae - s) == byte(b, be - s) do
				s = s + 1
			end
			while s > 0 and (is_cont(byte(a, ae - s + 1)) or is_cont(byte(b, be - s + 1))) do
				s = s - 1
			end
			if as + p < ae - s then
				ro[#ro + 1] = as + p
				ro[#ro + 1] = ae - s
			end
			if bs + p < be - s then
				rn[#rn + 1] = bs + p
				rn[#rn + 1] = be - s
			end
		else
			if hc_a > 0 then
				ro[#ro + 1] = sa[hs_a]
				ro[#ro + 1] = ea[hs_a + hc_a - 1]
			end
			if hc_b > 0 then
				rn[#rn + 1] = sb[hs_b]
				rn[#rn + 1] = eb[hs_b + hc_b - 1]
			end
		end
	end
	return merge_noise(ro), merge_noise(rn)
end
M.word_ranges = word_ranges

local function join(lines)
	if #lines == 0 then
		return ""
	end
	return concat(lines, "\n") .. "\n"
end

--- Full result (see engine/init.lua) for two line lists.
function M.diff_lines(a, b, opts)
	local word_max = opts.word_diff_max_lines or 1000
	local hunks = diff(join(a), join(b), {
		result_type = "indices",
		algorithm = "histogram",
		indent_heuristic = true,
	})
	local res = { hunks = {}, pairs = {}, old_ranges = {}, new_ranges = {}, added = 0, removed = 0 }
	for hi, h in ipairs(hunks) do
		local os_, oc, ns, nc = h[1], h[2], h[3], h[4]
		res.hunks[hi] = { os_, oc, ns, nc }
		res.added = res.added + nc
		res.removed = res.removed + oc
		local prs = {}
		if oc > 0 and nc > 0 and oc <= word_max and nc <= word_max then
			local ba, bb = {}, {}
			for i = 1, oc do
				ba[i] = a[os_ + i - 1]
			end
			for j = 1, nc do
				bb[j] = b[ns + j - 1]
			end
			for _, p in ipairs(pair_block(ba, bb)) do
				local ol, nl = os_ + p[1] - 1, ns + p[2] - 1
				prs[#prs + 1] = { ol, nl }
				local ro, rn = word_ranges(a[ol], b[nl])
				if #ro > 0 then
					res.old_ranges[ol] = ro
				end
				if #rn > 0 then
					res.new_ranges[nl] = rn
				end
			end
		end
		res.pairs[hi] = prs
	end
	return res
end

----------------------------------------------------------------------------------------
-- Documents (plain line lists)
----------------------------------------------------------------------------------------

local Doc = {}
Doc.__index = Doc
Doc.kind = "lua"

function M.doc()
	return setmetatable({ lines = {} }, Doc)
end

function Doc:set_lines(lines)
	local copy = {}
	for i = 1, #lines do
		copy[i] = lines[i]
	end
	self.lines = copy
end

function Doc:splice(first, old_count, new_lines)
	local cur = self.lines
	local n = #cur
	first = math.max(0, math.min(first, n))
	old_count = math.max(0, math.min(old_count, n - first))
	local out = {}
	for i = 1, first do
		out[i] = cur[i]
	end
	local k = first
	for i = 1, #new_lines do
		k = k + 1
		out[k] = new_lines[i]
	end
	for i = first + old_count + 1, n do
		k = k + 1
		out[k] = cur[i]
	end
	self.lines = out
end

function Doc:line_count()
	return #self.lines
end

function Doc:get_lines()
	return self.lines
end

function Doc:free()
	self.lines = {}
end

return M

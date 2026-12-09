-- Diff engine tests: nvim --clean --headless -l pack-local/diff-view/tests/test_engine.lua
-- Validity of every result (both backends), Rust vs vim.diff changed-line counts on
-- real config files and random edits, hand-written expected outputs, incremental
-- splices == full reload, UTF-8 safety, performance report.
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/lib/helpers.lua")
local engine = require("diff_view.engine")
local luab = require("diff_view.engine.lua")

local has_rust = engine.backend() == "rust"
print("backend: " .. engine.info())

-- deterministic PRNG
local seed = 12345
local function rnd(n)
	seed = (seed * 1103515245 + 12345) % 2147483648
	return n > 0 and (math.floor(seed / 65536) % n) or 0
end

local VOCAB = { "a", "b", "foo", "bar", "", "  x = 1", "end", "}", "function f()", "\treturn y", "é", "日本", "local count = 0", "if x then" }
local function word()
	return VOCAB[rnd(#VOCAB) + 1]
end

--- Checks that res turns a into b and that pairs/ranges are well-formed.
local function validate(a, b, res)
	local i, j = 0, 0 -- 0-based next unconsumed
	for _, h in ipairs(res.hunks) do
		local os_, oc, ns, nc = h[1], h[2], h[3], h[4]
		local s0 = oc > 0 and os_ - 1 or os_
		local t0 = nc > 0 and ns - 1 or ns
		if s0 < i or t0 < j or (s0 - i) ~= (t0 - j) or oc + nc == 0 then
			return false, "bad hunk layout"
		end
		for k = 0, s0 - i - 1 do
			if a[i + k + 1] ~= b[j + k + 1] then
				return false, "unchanged line differs"
			end
		end
		i, j = s0 + oc, t0 + nc
	end
	if #a - i ~= #b - j then
		return false, "tail length differs"
	end
	for k = 1, #a - i do
		if a[i + k] ~= b[j + k] then
			return false, "tail differs"
		end
	end
	local added, removed = 0, 0
	for hi, h in ipairs(res.hunks) do
		added, removed = added + h[4], removed + h[2]
		local last_o, last_n = 0, 0
		for _, p in ipairs(res.pairs[hi] or {}) do
			if p[1] < h[1] or p[1] >= h[1] + h[2] or p[2] < h[3] or p[2] >= h[3] + h[4] then
				return false, "pair outside hunk"
			end
			if p[1] <= last_o or p[2] <= last_n then
				return false, "pairs not increasing"
			end
			last_o, last_n = p[1], p[2]
		end
	end
	if added ~= res.added or removed ~= res.removed then
		return false, "counts"
	end
	for side, ranges in pairs({ old = res.old_ranges, new = res.new_ranges }) do
		local lines = side == "old" and a or b
		for l, r in pairs(ranges) do
			local line = lines[l]
			if not line then
				return false, "range on missing line"
			end
			for k = 1, #r, 2 do
				if not (r[k] < r[k + 1] and r[k + 1] <= #line and r[k] >= 0) then
					return false, "range outside line"
				end
				if k > 1 and r[k] < r[k - 1] then
					return false, "ranges overlap"
				end
			end
		end
	end
	return true
end

local function with_backend(name, fn)
	engine.set_backend(name == "lua" and "lua" or nil)
	local ok, err = pcall(fn)
	engine.set_backend(nil)
	if not ok then
		error(err, 0)
	end
end

local function changed(res)
	return res.added + res.removed
end

local function mutate(lines, edits)
	local out = vim.list_slice(lines)
	for _ = 1, edits do
		local pos = rnd(#out + 1) + 1
		local op = rnd(4)
		if op == 0 then
			table.insert(out, pos, word())
		elseif op == 1 and pos <= #out then
			table.remove(out, pos)
		elseif op == 2 and pos <= #out then
			out[pos] = out[pos] .. word()
		elseif pos <= #out then
			out[pos] = word()
		end
	end
	return out
end

----------------------------------------------------------------------------------------

H.test("backend reporting", function()
	H.check("backend is rust or lua", engine.backend() == "rust" or engine.backend() == "lua")
	engine.set_backend("lua")
	H.check("forced lua backend", engine.backend() == "lua")
	H.check("lua doc kind", engine.doc().kind == "lua")
	engine.set_backend(nil)
	if has_rust then
		H.check("rust doc kind", engine.doc().kind == "rust")
		H.check("library loaded", engine.loaded())
	end
end)

local CASES = {
	{
		name = "one-character edit",
		a = { "a", "local count1 = 1", "b" },
		b = { "a", "local count2 = 1", "b" },
		hunks = { { 2, 1, 2, 1 } },
		pairs = { { { 2, 2 } } },
		old_ranges = { [2] = { 11, 12 } },
		new_ranges = { [2] = { 11, 12 } },
	},
	{ name = "insert into empty", a = {}, b = { "a" }, hunks = { { 0, 0, 1, 1 } } },
	{ name = "delete all", a = { "a" }, b = {}, hunks = { { 1, 1, 0, 0 } } },
	{ name = "middle insert", a = { "x", "y" }, b = { "x", "z", "y" }, hunks = { { 1, 0, 2, 1 } } },
	{
		name = "blank-line boundary",
		a = { "fn a() {", "    x", "}", "", "fn c() {", "    z", "}" },
		b = { "fn a() {", "    x", "}", "", "fn b() {", "    y", "}", "", "fn c() {", "    z", "}" },
		hunks = { { 4, 0, 5, 4 } },
	},
	{
		name = "indent heuristic",
		a = { "if a then", "  one()", "end", "if b then", "  two()", "end" },
		b = { "if a then", "  one()", "end", "if c then", "  three()", "end", "if b then", "  two()", "end" },
		hunks = { { 3, 0, 4, 3 } },
	},
	{
		name = "renamed identifier",
		a = { "local foo = 1", "print(foo)" },
		b = { "local bar = 1", "print(bar)" },
		hunks = { { 1, 2, 1, 2 } },
		pairs = { { { 1, 1 }, { 2, 2 } } },
		old_ranges = { [1] = { 6, 9 }, [2] = { 6, 9 } },
		new_ranges = { [1] = { 6, 9 }, [2] = { 6, 9 } },
	},
	{ name = "unrelated lines unpaired", a = { "alpha beta gamma" }, b = { "1 + 2 == 3" }, pairs = { {} } },
	{ name = "utf8 refine", a = { "x = héllo" }, b = { "x = hallo" }, old_ranges = { [1] = { 5, 7 } }, new_ranges = { [1] = { 5, 6 } } },
	{ name = "utf8 cjk", a = { "x = 日本語" }, b = { "x = 日本人" }, old_ranges = { [1] = { 10, 13 } }, new_ranges = { [1] = { 10, 13 } } },
	{ name = "utf8 shared lead byte", a = { "x = aé" }, b = { "x = aè" }, old_ranges = { [1] = { 5, 7 } }, new_ranges = { [1] = { 5, 7 } } },
	{ name = "noise merge", a = { "f(a, b)" }, b = { "f(x, y)" }, old_ranges = { [1] = { 2, 6 } }, new_ranges = { [1] = { 2, 6 } } },
}

local function check_case(backend, c)
	local res = engine.diff_lines(c.a, c.b)
	local ok, why = validate(c.a, c.b, res)
	H.check(backend .. ": " .. c.name .. " valid", ok, why)
	for _, key in ipairs({ "hunks", "pairs", "old_ranges", "new_ranges" }) do
		if c[key] then
			H.check(backend .. ": " .. c.name .. " " .. key, vim.deep_equal(res[key], c[key]), { got = res[key], want = c[key] })
		end
	end
end

H.test("hand-written cases", function()
	if has_rust then
		with_backend("rust", function()
			for _, c in ipairs(CASES) do
				check_case("rust", c)
			end
		end)
	end
	-- the Lua fallback may group lines differently (xdiff); it must stay valid, and
	-- its pairing / word ranges follow the same rules
	with_backend("lua", function()
		for _, c in ipairs(CASES) do
			local res = engine.diff_lines(c.a, c.b)
			local ok, why = validate(c.a, c.b, res)
			H.check("lua: " .. c.name .. " valid", ok, why)
			if c.old_ranges then
				H.check("lua: " .. c.name .. " ranges", vim.deep_equal(res.old_ranges, c.old_ranges) and vim.deep_equal(res.new_ranges, c.new_ranges), res)
			end
		end
	end)
end)

-- real files from this config
local function config_files()
	local cfg = vim.fn.fnamemodify(H.plugin_root, ":h:h")
	local files = {}
	for _, pat in ipairs({ "lua/**/*.lua", "pack-local/*/lua/**/*.lua", "pack-local/*/specs/*.md", "docs/*.md" }) do
		vim.list_extend(files, vim.fn.globpath(cfg, pat, false, true))
	end
	return files
end

local function read_lines(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local s = f:read("*a")
	f:close()
	return require("diff_view.util").split_lines(s)
end

H.test("real config files: valid, rust within 5% of vim.diff", function()
	local files = config_files()
	local total_r, total_l, n, bad, worst = 0, 0, 0, 0, 0
	for _, path in ipairs(files) do
		local a = read_lines(path)
		if a and #a > 0 then
			for _ = 1, 3 do
				local b = mutate(a, 1 + rnd(12))
				local lres
				with_backend("lua", function()
					lres = engine.diff_lines(a, b)
				end)
				local ok, why = validate(a, b, lres)
				if not ok then
					bad = bad + 1
					print("  lua invalid on " .. path .. ": " .. why)
				end
				if has_rust then
					local rres = engine.diff_lines(a, b)
					local okr, whyr = validate(a, b, rres)
					if not okr then
						bad = bad + 1
						print("  rust invalid on " .. path .. ": " .. whyr)
					end
					total_r = total_r + changed(rres)
					total_l = total_l + changed(lres)
					local d = math.abs(changed(rres) - changed(lres))
					if d > worst then
						worst = d
					end
				end
				n = n + 1
			end
		end
	end
	H.check(("%d real-file rounds over %d files valid"):format(n, #files), bad == 0 and n > 0, bad)
	if has_rust then
		local ratio = total_l > 0 and math.abs(total_r - total_l) / total_l or 0
		print(("  changed lines: rust %d, vim.diff %d (%.2f%%), worst single diff %d lines"):format(total_r, total_l, ratio * 100, worst))
		H.check("rust changed-line count within 5% of vim.diff on real files", ratio <= 0.05, ratio)
	end
end)

H.test("3000 random edit rounds", function()
	local total_r, total_l, bad, per_case_bad = 0, 0, 0, 0
	for round = 1, 3000 do
		local a = {}
		for i = 1, rnd(40) do
			a[i] = word()
		end
		local b = rnd(5) == 0 and mutate({}, rnd(30)) or mutate(a, 1 + rnd(8))
		local lres
		with_backend("lua", function()
			lres = engine.diff_lines(a, b)
		end)
		local ok, why = validate(a, b, lres)
		if not ok then
			bad = bad + 1
			if bad < 4 then
				print("  lua invalid round " .. round .. ": " .. why)
			end
		end
		if has_rust then
			local rres = engine.diff_lines(a, b)
			local okr, whyr = validate(a, b, rres)
			if not okr then
				bad = bad + 1
				if bad < 4 then
					print("  rust invalid round " .. round .. ": " .. whyr, vim.inspect(a), vim.inspect(b))
				end
			end
			total_r, total_l = total_r + changed(rres), total_l + changed(lres)
			if math.abs(changed(rres) - changed(lres)) > math.max(2, changed(lres) * 0.05) then
				per_case_bad = per_case_bad + 1
			end
		end
	end
	H.check("all random rounds valid", bad == 0, bad)
	if has_rust then
		local ratio = total_l > 0 and math.abs(total_r - total_l) / total_l or 0
		print(("  changed lines: rust %d, vim.diff %d (%.2f%%); rounds differing by > max(2, 5%%): %d"):format(total_r, total_l, ratio * 100, per_case_bad))
		H.check("rust within 5% of vim.diff over random rounds", ratio <= 0.05, ratio)
	end
end)

H.test("incremental splices equal full reload", function()
	for _, backend in ipairs(has_rust and { "rust", "lua" } or { "lua" }) do
		with_backend(backend, function()
			local mismatches = 0
			for _ = 1, 300 do
				local a = {}
				for i = 1, 30 do
					a[i] = word()
				end
				local old = engine.doc()
				old:set_lines(a)
				local cur = vim.list_slice(a)
				local inc = engine.doc()
				inc:set_lines(cur)
				for _ = 1, 6 do
					local first = rnd(#cur + 1)
					local count = math.min(rnd(4), #cur - first)
					local add = {}
					for k = 1, rnd(4) do
						add[k] = word()
					end
					inc:splice(first, count, add)
					local nxt = {}
					for k = 1, first do
						nxt[#nxt + 1] = cur[k]
					end
					vim.list_extend(nxt, add)
					for k = first + count + 1, #cur do
						nxt[#nxt + 1] = cur[k]
					end
					cur = nxt
					local full = engine.doc()
					full:set_lines(cur)
					local r1, r2 = engine.diff(old, inc), engine.diff(old, full)
					if not vim.deep_equal(r1, r2) or inc:line_count() ~= #cur then
						mismatches = mismatches + 1
					end
					full:free()
				end
				old:free()
				inc:free()
			end
			H.check(backend .. ": splice == reload (1800 edits)", mismatches == 0, mismatches)
		end)
	end
end)

H.test("UTF-8: ranges never split a character", function()
	local pieces = { "é", "日本", "a", " ", "x", "è", "語", "_", "(", "ü" }
	local function line()
		local t = {}
		for k = 1, 1 + rnd(8) do
			t[k] = pieces[rnd(#pieces) + 1]
		end
		return table.concat(t)
	end
	local function boundary(s, i) -- 0-based byte offset
		if i <= 0 or i >= #s then
			return true
		end
		local c = s:byte(i + 1)
		return c < 128 or c >= 192
	end
	for _, backend in ipairs(has_rust and { "rust", "lua" } or { "lua" }) do
		with_backend(backend, function()
			local bad = 0
			for _ = 1, 2000 do
				local a, b = { "x = " .. line() }, { "x = " .. line() }
				local res = engine.diff_lines(a, b)
				for side, ranges in pairs({ a = res.old_ranges, b = res.new_ranges }) do
					local lines = side == "a" and a or b
					for l, r in pairs(ranges) do
						for k = 1, #r do
							if not boundary(lines[l], r[k]) then
								bad = bad + 1
							end
						end
					end
				end
			end
			H.check(backend .. ": UTF-8 boundaries", bad == 0, bad)
		end)
	end
end)

H.test("word_diff_max_lines and max_cost options", function()
	local a, b = {}, {}
	for i = 1, 30 do
		a[i] = "value " .. i
		b[i] = "value " .. (i + 1) .. " changed"
	end
	local res = engine.diff_lines(a, b, { word_diff_max_lines = 10 })
	H.check("blocks above word_diff_max_lines have no word ranges", next(res.old_ranges) == nil and next(res.new_ranges) == nil)
	local ok = validate(a, b, engine.diff_lines(a, b, { max_cost = 2 }))
	H.check("tiny max_cost still valid", ok)
end)

H.test("follow_line: a line followed through edits (both backends)", function()
	local base = {}
	for i = 1, 40 do
		base[i] = "line number " .. i
	end
	local function edit(fn)
		local t = vim.deepcopy(base)
		fn(t)
		return t
	end
	for _, name in ipairs({ "rust", "lua" }) do
		with_backend(name, function()
			local f = engine.follow_line
			local tag = name .. ": "
			H.check(tag .. "same text: same line", f(base, base, 20) == 20)
			local ins = edit(function(t)
				for k = 1, 5 do
					table.insert(t, 1, "new " .. k)
				end
			end)
			H.check(tag .. "5 lines added above: +5", f(base, ins, 20) == 25, f(base, ins, 20))
			H.check(tag .. "added below: unchanged", f(base, edit(function(t)
				table.insert(t, 30, "below")
			end), 20) == 20)
			H.check(tag .. "3 lines deleted above: -3", f(base, edit(function(t)
				table.remove(t, 5)
				table.remove(t, 5)
				table.remove(t, 5)
			end), 20) == 17)
			-- the line itself edited, with a new line put before it in the same block: the
			-- edited version (paired), not the block's first line
			local ed = edit(function(t)
				t[20] = "line number 20 and more"
				table.insert(t, 20, "zzz qqq completely different")
			end)
			H.check(tag .. "edited line: its new version", f(base, ed, 20) == 21, f(base, ed, 20))
			local del = edit(function(t)
				table.remove(t, 20)
				table.remove(t, 20)
			end)
			H.check(tag .. "deleted line: the line after the deletion", del[f(base, del, 20)] == "line number 22", f(base, del, 20))
			local tail = edit(function(t)
				for _ = 36, 40 do
					table.remove(t)
				end
			end)
			H.check(tag .. "deleted at the end: the last line", f(base, tail, 38) == 35, f(base, tail, 38))
			H.check(tag .. "everything deleted: line 1", f(base, {}, 20) == 1)
			H.check(tag .. "from an empty file: line 1", f({}, base, 1) == 1)
		end)
	end
end)

H.test("lua reference helpers", function()
	H.check("score identical", luab.score({ 1, 2 }, { 1, 2 }) == 1000)
	H.check("score empty", luab.score({}, {}) == 1000)
	H.check("merge noise", vim.deep_equal(luab.merge_noise({ 0, 2, 4, 6, 10, 12 }), { 0, 6, 10, 12 }))
end)

H.test("performance (reported)", function()
	local lines = {}
	for i = 1, 10000 do
		lines[i] = ("local value_%d = compute(%d) -- line %d"):format(i, i * 7, i)
	end
	for _, backend in ipairs(has_rust and { "rust", "lua" } or { "lua" }) do
		with_backend(backend, function()
			local old, new = engine.doc(), engine.doc()
			old:set_lines(lines)
			new:set_lines(lines)
			engine.diff(old, new)
			local runs = backend == "rust" and 200 or 20
			local t0 = vim.uv.hrtime()
			for k = 1, runs do
				local row = 1 + (k * 37) % 9999
				new:splice(row, 1, { ("local value_%d = compute(%d) -- edited %d"):format(row, row, k) })
				engine.diff(old, new)
			end
			local ms = (vim.uv.hrtime() - t0) / 1e6 / runs
			print(("  %s: 10,000-line file, one-line edit, splice + re-diff: %.3f ms"):format(backend, ms))
			if backend == "rust" then
				H.check("rust re-diff under 2 ms (target)", ms < 2 or os.getenv("DV_PERF_LENIENT") ~= nil, ms)
			end
			-- many changes
			local b = {}
			for i = 1, 10000 do
				b[i] = i % 5 == 0 and lines[i] .. " x" or lines[i]
			end
			local t1 = vim.uv.hrtime()
			local res = engine.diff_lines(lines, b)
			print(("  %s: 10,000 lines with 2,000 changed lines, full diff: %.1f ms (%d hunks)"):format(backend, (vim.uv.hrtime() - t1) / 1e6, #res.hunks))
		end)
	end
end)

H.finish("engine")

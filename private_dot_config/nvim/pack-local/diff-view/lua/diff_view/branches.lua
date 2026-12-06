-- Which local/remote branches contain each commit (:diffLog), ordered: the branch whose
-- tip was updated longest ago first, then the rest newest-updated first.
-- Rust: one streaming `git rev-list --topo-order --parents --stdin` with the branch
-- tips on stdin, stopped as soon as every target commit has arrived.
-- Fallback: `git for-each-ref --contains <hash>` per commit (callers ask only for the
-- commits they show).
local git = require("diff_view.git")
local cffi = require("diff_view.engine.ffi")

local M = {}

local REF_FORMAT = "%(objectname)%00%(committerdate:unix)%00%(refname:short)%00%(symref)"

local forced_fallback = false -- tests

--- True when the Rust branch index is available.
function M.available()
	if forced_fallback then
		return false
	end
	return cffi.load() ~= nil
end

function M._force_fallback(on)
	forced_fallback = on and true or false
end

--- Parse for-each-ref output into { {oid, time, name}, ... } sorted newest first.
local function parse_refs(out)
	local refs = {}
	for line in out:gmatch("[^\n]+") do
		local oid, t, name, symref = line:match("^(%x+)%z(%d*)%z([^%z]*)%z?(.*)$")
		if oid and name ~= "" and (symref == nil or symref == "") then
			refs[#refs + 1] = { oid = oid, time = tonumber(t) or 0, name = name }
		end
	end
	table.sort(refs, function(a, b)
		if a.time ~= b.time then
			return a.time > b.time
		end
		return a.name < b.name
	end)
	return refs
end
M._parse_refs = parse_refs

--- Display order for refs sorted newest first: the last (oldest) first, then the rest.
---@param names string[] newest first
---@return string[]
function M.order(names)
	local n = #names
	if n <= 1 then
		return names
	end
	local out = { names[n] }
	for i = 1, n - 1 do
		out[#out + 1] = names[i]
	end
	return out
end

local function sanitize(s)
	return require("pack_local.util").sanitize(s)
end

--- Branch list for one commit (fallback path). `cb(names)`; {} when none.
---@param root string
---@param hash string
---@param cb fun(names: string[])
function M.contains(root, hash, cb)
	git.run(root, { "for-each-ref", "--contains", hash, "--format=" .. REF_FORMAT, "refs/heads", "refs/remotes" }, {}, function(res)
		if res.code ~= 0 then
			return cb({})
		end
		local names = {}
		for _, r in ipairs(parse_refs(res.stdout)) do
			names[#names + 1] = sanitize(r.name)
		end
		cb(M.order(names))
	end)
end

--- Branch lists for many commits. `cb(results)` with results[hash] = names ({} = none).
--- Returns a handle with :cancel().
---@param root string
---@param targets string[] full hex hashes
---@param cb fun(results: table<string, string[]>)
function M.index(root, targets, cb)
	local handle = { cancelled = false }
	local proc
	function handle:cancel()
		self.cancelled = true
		if proc then
			if proc.kill then
				proc:kill()
			elseif proc.cancel then
				proc:cancel()
			end
		end
	end
	local uniq, seen = {}, {}
	for _, h in ipairs(targets) do
		if not seen[h] and (#h == 40 or #h == 64) and h:match("^%x+$") then
			seen[h] = true
			uniq[#uniq + 1] = h
		end
	end
	local function deliver(results)
		if not handle.cancelled then
			handle.cancelled = true
			cb(results)
		end
	end
	if #uniq == 0 then
		vim.schedule(function()
			deliver({})
		end)
		return handle
	end

	if not M.available() then
		-- fallback: one for-each-ref --contains per commit, 4 at a time
		local results, next_i, active = {}, 1, 0
		local function pump()
			if handle.cancelled then
				return
			end
			while active < 4 and next_i <= #uniq do
				local h = uniq[next_i]
				next_i = next_i + 1
				active = active + 1
				M.contains(root, h, function(names)
					active = active - 1
					results[h] = names
					if next_i > #uniq and active == 0 then
						deliver(results)
					else
						pump()
					end
				end)
			end
		end
		pump()
		return handle
	end

	git.run(root, { "for-each-ref", "--format=" .. REF_FORMAT, "refs/heads", "refs/remotes" }, {}, function(res)
		if handle.cancelled then
			return
		end
		local refs = res.code == 0 and parse_refs(res.stdout) or {}
		local results = {}
		if #refs == 0 then
			for _, h in ipairs(uniq) do
				results[h] = {}
			end
			return deliver(results)
		end
		local lib, ffi = cffi.load()
		local tips = {}
		for i, r in ipairs(refs) do
			tips[i] = r.oid
		end
		local tip_text = table.concat(tips, "\n") .. "\n"
		local bi = lib.dv_bi_new(tip_text, #tip_text, #tips)
		if bi == nil then
			M._force_fallback(true)
			local h = M.index(root, uniq, cb)
			M._force_fallback(false)
			proc = h
			return
		end
		bi = ffi.gc(bi, lib.dv_bi_free)
		local target_text = table.concat(uniq, "\n") .. "\n"
		lib.dv_bi_targets(bi, target_text, #target_text, #uniq)
		local out = ffi.new("int32_t[?]", #refs)
		local finished = false
		local function finish()
			if finished then
				return
			end
			finished = true
			for i, h in ipairs(uniq) do
				local n = lib.dv_bi_result(bi, i - 1, out, #refs)
				local names = {}
				for k = 0, n - 1 do
					local r = refs[out[k] + 1]
					if r then
						names[#names + 1] = sanitize(r.name)
					end
				end
				results[h] = names
			end
			ffi.gc(bi, nil)
			lib.dv_bi_free(bi)
			deliver(results)
		end
		proc = git.stream(root, { "rev-list", "--topo-order", "--parents", "--stdin" }, {
			stdin = tip_text,
			on_chunk = function(data)
				if finished or handle.cancelled then
					return
				end
				local r = lib.dv_bi_feed(bi, data, #data)
				if r ~= 0 then -- 1: every target arrived; < 0: bad input
					proc:kill()
					finish()
				end
			end,
			on_exit = function()
				if not handle.cancelled then
					finish()
				end
			end,
		})
	end)
	return handle
end

return M

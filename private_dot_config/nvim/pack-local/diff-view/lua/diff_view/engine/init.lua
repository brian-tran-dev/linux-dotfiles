-- diff-view diff engine: Rust (lib/libdiff_view_core.so through LuaJIT FFI) when a
-- compatible build exists, else the pure-Lua backend. Both return the same Result:
--   hunks      { {os, oc, ns, nc}, ... }  unified convention (count 0: start = line after
--              which the other side's lines go, 0 = before the first line)
--   pairs      { [hunk_index] = { {old_line, new_line}, ... } }  1-based, in order
--   old_ranges { [old_line] = { bs, be, ... } }  0-based bytes, exclusive end
--   new_ranges { [new_line] = { bs, be, ... } }
--   added, removed  total added / removed lines
local cffi = require("diff_view.engine.ffi")
local luab = require("diff_view.engine.lua")

local M = {}

M.lib_name = cffi.lib_name
M.lib_path = cffi.lib_path
M.root = cffi.root

local forced -- "lua" | nil (tests)

local function rust()
	if forced == "lua" then
		return nil
	end
	return cffi.load()
end

--- "rust" or "lua"
function M.backend()
	return rust() and "rust" or "lua"
end

--- True when the Rust library is loaded in this Neovim (a rebuild needs a restart).
function M.loaded()
	return cffi.loaded()
end

--- Force a backend for documents created from now on ("lua", or nil for automatic).
function M.set_backend(name)
	forced = name == "lua" and "lua" or nil
end

function M.info()
	if M.backend() == "rust" then
		return "Rust (" .. M.lib_path .. ")"
	end
	local why = vim.uv.fs_stat(M.lib_path) and "library present but not usable (ABI mismatch?)"
		or "library not built: run :DiffViewBuild"
	return "Lua fallback (" .. why .. ")"
end

local function defaults(opts)
	opts = opts or {}
	local ok, config = pcall(require, "diff_view.config")
	local o = ok and config.options or {}
	return {
		max_cost = opts.max_cost or o.max_cost or 4096,
		word_diff_max_lines = opts.word_diff_max_lines or o.word_diff_max_lines or 1000,
	}
end

local function join(lines)
	if #lines == 0 then
		return ""
	end
	return table.concat(lines, "\n") .. "\n"
end

----------------------------------------------------------------------------------------
-- Rust documents
----------------------------------------------------------------------------------------

local RDoc = {}
RDoc.__index = RDoc
RDoc.kind = "rust"

local function rdoc()
	local lib, ffi = rust()
	local ptr = lib.dv_doc_new()
	if ptr == nil then
		error("diff-view: out of memory")
	end
	return setmetatable({ ptr = ffi.gc(ptr, lib.dv_doc_free), lib = lib, ffi = ffi, n = 0 }, RDoc)
end

function RDoc:set_lines(lines)
	local text = join(lines)
	local n = self.lib.dv_doc_set(self.ptr, text, #text)
	if n < 0 then
		error("diff-view: dv_doc_set failed")
	end
	self.n = n
end

function RDoc:splice(first, old_count, new_lines)
	first = math.max(0, math.min(first, self.n))
	old_count = math.max(0, math.min(old_count, self.n - first))
	local text = join(new_lines)
	local n = self.lib.dv_doc_splice(self.ptr, first, old_count, text, #text)
	if n < 0 then
		error("diff-view: dv_doc_splice failed")
	end
	self.n = n
end

function RDoc:line_count()
	return self.n
end

function RDoc:free()
	if self.ptr ~= nil then
		local ptr = self.ptr
		self.ptr = nil
		self.ffi.gc(ptr, nil)
		self.lib.dv_doc_free(ptr)
	end
end

local function rust_diff(old, new, o)
	local lib = old.lib
	local n = lib.dv_diff(old.ptr, new.ptr, o.max_cost, o.word_diff_max_lines)
	if n < 0 then
		error("diff-view: dv_diff failed")
	end
	local r = lib.dv_result(new.ptr)
	local res = { hunks = {}, pairs = {}, old_ranges = {}, new_ranges = {}, added = 0, removed = 0 }
	local hunks, prs, oldr, newr = res.hunks, res.pairs, res.old_ranges, res.new_ranges
	local cur
	local added, removed = 0, 0
	for i = 0, n - 1 do
		local o5 = i * 5
		local t = r[o5]
		if t == 1 then
			local h = { r[o5 + 1], r[o5 + 2], r[o5 + 3], r[o5 + 4] }
			hunks[#hunks + 1] = h
			removed = removed + h[2]
			added = added + h[4]
			cur = {}
			prs[#hunks] = cur
		elseif t == 2 then
			cur[#cur + 1] = { r[o5 + 1], r[o5 + 2] }
		elseif t == 3 then
			local l = r[o5 + 1]
			local list = oldr[l]
			if not list then
				list = {}
				oldr[l] = list
			end
			list[#list + 1] = r[o5 + 2]
			list[#list + 1] = r[o5 + 3]
		elseif t == 4 then
			local l = r[o5 + 1]
			local list = newr[l]
			if not list then
				list = {}
				newr[l] = list
			end
			list[#list + 1] = r[o5 + 2]
			list[#list + 1] = r[o5 + 3]
		end
	end
	res.added, res.removed = added, removed
	return res
end

----------------------------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------------------------

--- New empty document for the active backend.
function M.doc()
	if rust() then
		return rdoc()
	end
	return luab.doc()
end

--- Diff two documents (created by M.doc()).
function M.diff(old_doc, new_doc, opts)
	local o = defaults(opts)
	if old_doc.kind == "rust" and new_doc.kind == "rust" and old_doc.ptr ~= nil and new_doc.ptr ~= nil then
		return rust_diff(old_doc, new_doc, o)
	end
	if old_doc.kind == "lua" and new_doc.kind == "lua" then
		return luab.diff_lines(old_doc.lines, new_doc.lines, o)
	end
	error("diff-view: engine.diff needs two documents of the same backend")
end

--- Diff two line lists without keeping documents.
function M.diff_lines(old_lines, new_lines, opts)
	local o = defaults(opts)
	if rust() then
		local a, b = rdoc(), rdoc()
		a:set_lines(old_lines)
		b:set_lines(new_lines)
		local res = rust_diff(a, b, o)
		a:free()
		b:free()
		return res
	end
	return luab.diff_lines(old_lines, new_lines, o)
end

--- Where line `lnum` of `old_lines` went in `new_lines`: shifted by the lines added and
--- removed above it; inside a changed block, the line it pairs with (edited in place),
--- else the line at the same place in the block (the line after it when the block was
--- only deleted). Clamped to the new lines.
---@param old_lines string[]
---@param new_lines string[]
---@param lnum integer
---@return integer
function M.follow_line(old_lines, new_lines, lnum)
	local n = #new_lines
	local function clamp(x)
		return math.max(1, math.min(x, math.max(n, 1)))
	end
	if #old_lines == 0 then
		return 1 -- no line to follow
	end
	local res = M.diff_lines(old_lines, new_lines)
	local shift = 0
	for hi, h in ipairs(res.hunks) do
		local os_, oc, ns, nc = h[1], h[2], h[3], h[4]
		-- a side with no lines sits after line `start`
		local ofirst = oc > 0 and os_ or os_ + 1
		local nfirst = nc > 0 and ns or ns + 1
		if lnum < ofirst then
			break
		end
		if lnum < ofirst + oc then
			for _, p in ipairs(res.pairs[hi] or {}) do
				if p[1] == lnum then
					return clamp(p[2])
				end
			end
			return clamp(nfirst + math.floor((lnum - ofirst) * nc / oc))
		end
		shift = (nfirst + nc) - (ofirst + oc)
	end
	return clamp(lnum + shift)
end

return M

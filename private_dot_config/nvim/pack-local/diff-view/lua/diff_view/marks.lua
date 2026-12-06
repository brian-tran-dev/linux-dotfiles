-- Read marks (specs/marks.md): in memory only, keyed by path with a fingerprint of
-- the file's diff, so a mark clears itself when the diff changes.
local uv = vim.uv

local M = {}

---@class DVMark
---@field old string           old side blob id ("" = none)
---@field new string           new side blob id, or "W" for the working tree
---@field size integer|nil     working tree stat at mark time
---@field mtime integer|nil
---@field hash string|nil      working tree content hash (filled lazily)

---@type table<string, DVMark>
local marks = {}

local function stat_of(abs)
	local st = uv.fs_stat(abs)
	if not st then
		return nil
	end
	return st.size, st.mtime.sec * 1000000000 + st.mtime.nsec
end

local function hash_file(abs)
	local f = io.open(abs, "rb")
	if not f then
		return nil
	end
	local data = f:read("*a")
	f:close()
	return vim.fn.sha256(data)
end

local function fingerprint(root, f)
	local fp = { old = f.old_sha or "", new = f.worktree and "W" or (f.new_sha or "") }
	if f.worktree and not f.deleted then
		fp.size, fp.mtime = stat_of(root .. "/" .. f.path)
	end
	return fp
end

--- Is this file marked (and its diff unchanged)?
---@param root string
---@param f DVFile
function M.is_marked(root, f)
	local m = marks[f.path]
	if not m then
		return false
	end
	if m.old ~= (f.old_sha or "") then
		return false
	end
	if f.worktree then
		if m.new ~= "W" then
			return false
		end
		if f.deleted then
			return m.size == nil
		end
		local size, mtime = stat_of(root .. "/" .. f.path)
		if size == m.size and mtime == m.mtime then
			return true
		end
		-- stat changed: confirm with the content hash
		m.hash = m.hash or false
		local h = hash_file(root .. "/" .. f.path)
		if m.hash and h == m.hash then
			m.size, m.mtime = size, mtime
			return true
		end
		return false
	end
	return m.new == (f.new_sha or "")
end

---@param root string
---@param files DVFile[]
function M.mark(root, files)
	for _, f in ipairs(files) do
		local fp = fingerprint(root, f)
		if f.worktree and not f.deleted then
			fp.hash = hash_file(root .. "/" .. f.path)
		end
		marks[f.path] = fp
	end
end

---@param files DVFile[]
function M.unmark(files)
	for _, f in ipairs(files) do
		marks[f.path] = nil
	end
end

function M.clear()
	marks = {}
end

--- Drop marks whose file's diff changed (called on refresh with the new list).
---@param root string
---@param files DVFile[]
function M.prune(root, files)
	for _, f in ipairs(files) do
		if marks[f.path] and not M.is_marked(root, f) then
			marks[f.path] = nil
		end
	end
end

function M.count()
	local n = 0
	for _ in pairs(marks) do
		n = n + 1
	end
	return n
end

M._marks = function()
	return marks
end

return M

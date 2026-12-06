-- The side-menu file tree as one flat pre-order array (specs/file-tree.md).
-- Each node stores parent index, depth and `last` (index just past its subtree), so
-- expand/collapse, sibling jumps and folder operations touch one contiguous range.
local M = {}

---@class DVNode
---@field kind "dir"|"file"
---@field name string        display name (flattened chains: "a/b/c")
---@field path string        repo-relative path (dirs without trailing slash)
---@field depth integer      0 = top level
---@field parent integer     index of the parent dir node (0 = root)
---@field last integer       index just past this node's subtree
---@field expanded boolean|nil
---@field file DVFile|nil
---@field added integer
---@field removed integer
---@field count integer      files in the subtree (1 for a file)

---@class DVTree
---@field nodes DVNode[]
local Tree = {}
Tree.__index = Tree

local function lower(s)
	return s:lower()
end

--- Build the tree from file entries.
---@param files DVFile[]
---@param opts? { flatten_dirs?: boolean, expanded?: table<string, boolean> }  expanded: dir path -> state to keep
---@return DVTree
function M.build(files, opts)
	opts = opts or {}
	local flatten = opts.flatten_dirs ~= false
	local keep = opts.expanded or {}
	local root = { dirs = {}, files = {}, name = "", path = "" }
	for _, f in ipairs(files) do
		local dir = root
		local segs = vim.split(f.path, "/", { plain = true })
		for i = 1, #segs - 1 do
			local s = segs[i]
			local sub = dir.dirs[s]
			if not sub then
				sub = { dirs = {}, files = {}, name = s, path = dir.path == "" and s or (dir.path .. "/" .. s) }
				dir.dirs[s] = sub
			end
			dir = sub
		end
		dir.files[#dir.files + 1] = { name = segs[#segs], file = f }
	end

	local nodes = {}
	local function sorted_dirs(d)
		local list = {}
		for _, sub in pairs(d.dirs) do
			list[#list + 1] = sub
		end
		table.sort(list, function(a, b)
			local la, lb = lower(a.name), lower(b.name)
			if la == lb then
				return a.name < b.name
			end
			return la < lb
		end)
		return list
	end

	local function add_dir(d, depth, parent)
		-- flatten single-child chains: a dir with no files and exactly one subdir
		local name, cur = d.name, d
		if flatten then
			while #cur.files == 0 do
				local only, n = nil, 0
				for _, sub in pairs(cur.dirs) do
					only = sub
					n = n + 1
				end
				if n ~= 1 then
					break
				end
				name = name .. "/" .. only.name
				cur = only
			end
		end
		local idx = #nodes + 1
		local node = {
			kind = "dir",
			name = name,
			path = cur.path,
			depth = depth,
			parent = parent,
			expanded = keep[cur.path] ~= false,
			added = 0,
			removed = 0,
			count = 0,
		}
		nodes[idx] = node
		for _, sub in ipairs(sorted_dirs(cur)) do
			add_dir(sub, depth + 1, idx)
		end
		local fl = cur.files
		table.sort(fl, function(a, b)
			local la, lb = lower(a.name), lower(b.name)
			if la == lb then
				return a.name < b.name
			end
			return la < lb
		end)
		for _, fe in ipairs(fl) do
			local f = fe.file
			nodes[#nodes + 1] = {
				kind = "file",
				name = fe.name,
				path = f.path,
				depth = depth + 1,
				parent = idx,
				last = #nodes + 2,
				file = f,
				added = f.added or 0,
				removed = f.removed or 0,
				count = 1,
			}
		end
		node.last = #nodes + 1
	end

	for _, sub in ipairs(sorted_dirs(root)) do
		add_dir(sub, 0, 0)
	end
	table.sort(root.files, function(a, b)
		local la, lb = lower(a.name), lower(b.name)
		if la == lb then
			return a.name < b.name
		end
		return la < lb
	end)
	for _, fe in ipairs(root.files) do
		local f = fe.file
		nodes[#nodes + 1] = {
			kind = "file",
			name = fe.name,
			path = f.path,
			depth = 0,
			parent = 0,
			last = #nodes + 2,
			file = f,
			added = f.added or 0,
			removed = f.removed or 0,
			count = 1,
		}
	end
	local t = setmetatable({ nodes = nodes }, Tree)
	t:recount()
	return t
end

--- Recompute folder totals (after line counts change).
function Tree:recount()
	local nodes = self.nodes
	for i = #nodes, 1, -1 do
		local n = nodes[i]
		if n.kind == "dir" then
			local a, r, c = 0, 0, 0
			local j = i + 1
			while j < n.last do
				local ch = nodes[j]
				if ch.parent == i then
					a, r, c = a + ch.added, r + ch.removed, c + ch.count
				end
				j = ch.last
			end
			n.added, n.removed, n.count = a, r, c
		else
			n.added, n.removed = n.file.added or 0, n.file.removed or 0
		end
	end
end

--- Node indices of the visible rows, in order.
---@return integer[]
function Tree:visible()
	local rows, nodes, i = {}, self.nodes, 1
	while i <= #nodes do
		rows[#rows + 1] = i
		local n = nodes[i]
		if n.kind == "dir" and not n.expanded then
			i = n.last
		else
			i = i + 1
		end
	end
	return rows
end

function Tree:next_sibling(i)
	local n = self.nodes[i]
	local j = n.last
	local m = self.nodes[j]
	if m and m.parent == n.parent then
		return j
	end
end

function Tree:prev_sibling(i)
	local p = self.nodes[i].parent
	for k = i - 1, p + 1, -1 do
		if self.nodes[k].parent == p then
			return k
		end
	end
end

--- Ancestor indices of node i, nearest first.
function Tree:ancestors(i)
	local out = {}
	local p = self.nodes[i] and self.nodes[i].parent or 0
	while p > 0 do
		out[#out + 1] = p
		p = self.nodes[p].parent
	end
	return out
end

--- Collapse every folder except `i`'s ancestors and `i`'s own subtree (kept as is).
--- On a file, acts on its parent folder.
function Tree:collapse_others(i)
	local nodes = self.nodes
	local t = nodes[i].kind == "dir" and i or nodes[i].parent
	local keep = {}
	if t > 0 then
		for _, a in ipairs(self:ancestors(t)) do
			keep[a] = true
		end
	end
	for k, n in ipairs(nodes) do
		if n.kind == "dir" then
			if keep[k] then
				n.expanded = true
			elseif t > 0 and k >= t and k < nodes[t].last then
				-- this folder and its subtree keep their state
			else
				n.expanded = false
			end
		end
	end
end

function Tree:expand_all()
	for _, n in ipairs(self.nodes) do
		if n.kind == "dir" then
			n.expanded = true
		end
	end
end

--- Make node i visible by expanding its ancestors.
function Tree:reveal(i)
	for _, a in ipairs(self:ancestors(i)) do
		self.nodes[a].expanded = true
	end
end

--- File node indices in node i's subtree (or {i} for a file).
function Tree:files_in(i)
	local n = self.nodes[i]
	if n.kind == "file" then
		return { i }
	end
	local out = {}
	for k = i + 1, n.last - 1 do
		if self.nodes[k].kind == "file" then
			out[#out + 1] = k
		end
	end
	return out
end

--- Index of the node with this path ("file" or "dir"), or nil.
function Tree:find(path, kind)
	for k, n in ipairs(self.nodes) do
		if n.path == path and (kind == nil or n.kind == kind) then
			return k
		end
	end
end

--- Expansion state by dir path (to rebuild without losing it).
function Tree:expanded_state()
	local st = {}
	for _, n in ipairs(self.nodes) do
		if n.kind == "dir" then
			st[n.path] = n.expanded
		end
	end
	return st
end

--- All file nodes in tree order.
function Tree:file_nodes()
	local out = {}
	for k, n in ipairs(self.nodes) do
		if n.kind == "file" then
			out[#out + 1] = k
		end
	end
	return out
end

return M

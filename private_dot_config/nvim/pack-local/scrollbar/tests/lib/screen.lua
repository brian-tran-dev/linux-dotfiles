-- A child Neovim with a UI attached, for reading the composed screen (floats blended
-- in) the way a terminal gets it. Plain msgpack-RPC over the child's stdio: requests
-- get answers; redraw notifications (grid_line, hl_attr_define, ...) keep a copy of
-- the screen, as a terminal would.
local uv = vim.uv

local S = {}
S.__index = S

---@param cols integer
---@param rows integer
---@param args? string[] extra arguments for the child
function S.new(cols, rows, args)
	local self = setmetatable({ buf = "", replies = {}, next_id = 1, grid = {}, attrs = {}, flushes = 0 }, S)
	self.cols, self.rows = cols, rows
	self.stdin, self.stdout = uv.new_pipe(), uv.new_pipe()
	local argv = { "--embed", "--clean", "-n", "-i", "NONE" }
	vim.list_extend(argv, args or {})
	self.proc = uv.spawn(vim.v.progpath, { args = argv, stdio = { self.stdin, self.stdout, nil } }, function() end)
	assert(self.proc, "spawn failed")
	self.stdout:read_start(function(_, data)
		if data then
			self.buf = self.buf .. data
		end
	end)
	self:request("nvim_ui_attach", cols, rows, { rgb = true, ext_linegrid = true })
	return self
end

function S:_drain()
	while #self.buf > 0 do
		local ok, obj, pos = pcall(vim.mpack.Unpacker(), self.buf, 1)
		if not ok or obj == nil then
			return -- incomplete: wait for more
		end
		self.buf = self.buf:sub(pos)
		if obj[1] == 1 then -- response: [1, id, err, result]
			self.replies[obj[2]] = { err = obj[3], result = obj[4] }
		elseif obj[1] == 2 and obj[2] == "redraw" then
			for _, ev in ipairs(obj[3]) do
				self:_event(ev)
			end
		end
	end
end

function S:_event(ev)
	local name = ev[1]
	for i = 2, #ev do
		local a = ev[i]
		if name == "hl_attr_define" then
			self.attrs[a[1]] = a[2]
		elseif name == "grid_resize" and a[1] == 1 then
			self.cols, self.rows = a[2], a[3]
		elseif name == "grid_clear" and a[1] == 1 then
			self.grid = {}
		elseif name == "grid_line" and a[1] == 1 then
			local row, col, hl = a[2], a[3], 0
			local line = self.grid[row] or {}
			self.grid[row] = line
			for _, cell in ipairs(a[4]) do
				hl = cell[2] or hl
				for _ = 1, cell[3] or 1 do
					line[col] = { cell[1], hl }
					col = col + 1
				end
			end
		elseif name == "grid_scroll" and a[1] == 1 then
			local top, bot, left, right, rows = a[2], a[3], a[4], a[5], a[6]
			local from, to, step = top, bot - 1, 1
			if rows < 0 then
				from, to, step = bot - 1, top, -1
			end
			for r = from, to, step do
				local src = r + rows
				if src >= top and src < bot then
					self.grid[r] = self.grid[r] or {}
					for c = left, right - 1 do
						self.grid[r][c] = (self.grid[src] or {})[c]
					end
				end
			end
		elseif name == "flush" then
			self.flushes = self.flushes + 1
		end
	end
end

--- Call an API function in the child and wait for the answer.
function S:request(method, ...)
	local id = self.next_id
	self.next_id = id + 1
	self.stdin:write(vim.mpack.encode({ 0, id, method, { ... } }))
	local reply
	vim.wait(10000, function()
		self:_drain()
		reply = self.replies[id]
		return reply ~= nil
	end, 5)
	assert(reply, "no reply to " .. method)
	self.replies[id] = nil
	if reply.err ~= nil and reply.err ~= vim.NIL then
		error(method .. ": " .. vim.inspect(reply.err), 2)
	end
	return reply.result
end

--- Run Lua in the child; returns its result.
function S:lua(code, ...)
	return self:request("nvim_exec_lua", code, { ... })
end

--- Redraw and wait until the screen is flushed.
function S:sync()
	local before = self.flushes
	self:lua("vim.cmd('redraw')")
	vim.wait(2000, function()
		self:_drain()
		return self.flushes > before
	end, 5)
end

--- The composed cell at 0-based (row, col) as the terminal draws it: text, RGB
--- foreground / background (nil = the terminal's default).
function S:cell(row, col, nosync)
	if not nosync then
		self:sync()
	end
	local c = (self.grid[row] or {})[col] or { " ", 0 }
	local a = self.attrs[c[2]] or {}
	return { text = c[1], fg = a.foreground, bg = a.background, attrs = a }
end

--- One screen row as text.
function S:line(row, nosync)
	if not nosync then
		self:sync()
	end
	local out = {}
	for c = 0, self.cols - 1 do
		out[#out + 1] = ((self.grid[row] or {})[c] or { " " })[1]
	end
	return table.concat(out)
end

function S:close()
	pcall(function()
		self.stdin:write(vim.mpack.encode({ 2, "nvim_command", { "qa!" } }))
	end)
	vim.wait(200, function()
		return not self.proc:is_active()
	end)
	if self.proc:is_active() then
		self.proc:kill("sigkill")
	end
	self.stdout:close()
	self.stdin:close()
end

return S

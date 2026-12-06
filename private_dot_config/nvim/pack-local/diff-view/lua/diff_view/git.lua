-- Git access for diff-view: hardened argv/env, async runs, streaming, and one
-- long-running `git cat-file --batch -Z` per session for file contents.
-- No network (protocol.allow=never), never writes the repository, no shell strings.
local uv = vim.uv

local M = {}

local PREFIX = {
	"--no-pager",
	"-c",
	"protocol.allow=never",
	"-c",
	"core.fsmonitor=false",
	"-c",
	"log.showSignature=false",
	"-c",
	"color.ui=never",
}

local ENV = {
	GIT_TERMINAL_PROMPT = "0",
	GIT_OPTIONAL_LOCKS = "0",
	GIT_LITERAL_PATHSPECS = "1",
	GIT_NO_LAZY_FETCH = "1",
}

--- Full argv for `git <args>` in `root` with every hardening flag. `diff` commands
--- also get --no-ext-diff --no-textconv.
---@param root string|nil  repository root (nil: no -C)
---@param args string[]
---@return string[]
function M.argv(root, args)
	local argv = { "git" }
	if root then
		argv[#argv + 1] = "-C"
		argv[#argv + 1] = root
	end
	vim.list_extend(argv, PREFIX)
	for i, a in ipairs(args) do
		argv[#argv + 1] = a
		if i == 1 and a == "diff" then
			argv[#argv + 1] = "--no-ext-diff"
			argv[#argv + 1] = "--no-textconv"
		end
	end
	return argv
end

--- Environment for git processes (merged into Neovim's environment).
---@param extra? table<string,string>
function M.env(extra)
	local env = vim.deepcopy(ENV)
	for k, v in pairs(extra or {}) do
		env[k] = v
	end
	return env
end

-- Tests replace this to observe every spawned argv.
M.system = vim.system

---@class DVGitResult
---@field code integer
---@field stdout string
---@field stderr string

--- Run git asynchronously. `cb(res)` runs on the main loop.
---@param root string|nil
---@param args string[]
---@param opts? { stdin?: string, env?: table<string,string>, timeout?: integer }
---@param cb fun(res: DVGitResult)
---@return vim.SystemObj|nil
function M.run(root, args, opts, cb)
	opts = opts or {}
	local ok, obj = pcall(M.system, M.argv(root, args), {
		env = M.env(opts.env),
		stdin = opts.stdin,
		text = false,
		timeout = opts.timeout,
	}, function(res)
		vim.schedule(function()
			cb({ code = res.code, stdout = res.stdout or "", stderr = res.stderr or "" })
		end)
	end)
	if not ok then
		vim.schedule(function()
			cb({ code = -1, stdout = "", stderr = tostring(obj) })
		end)
		return nil
	end
	return obj
end

--- Run git and stream stdout. `on_chunk(data)` and `on_exit(code)` run on the main
--- loop, in order. Returns an object with :kill().
---@param root string|nil
---@param args string[]
---@param opts { stdin?: string, env?: table<string,string>, on_chunk: fun(data: string), on_exit?: fun(code: integer) }
function M.stream(root, args, opts)
	local killed = false
	local ok, obj = pcall(M.system, M.argv(root, args), {
		env = M.env(opts.env),
		stdin = opts.stdin,
		text = false,
		stdout = function(_, data)
			if data and not killed then
				vim.schedule(function()
					if not killed then
						opts.on_chunk(data)
					end
				end)
			end
		end,
	}, function(res)
		vim.schedule(function()
			if not killed and opts.on_exit then
				opts.on_exit(res.code)
			end
		end)
	end)
	local handle = {}
	function handle:kill()
		if killed then
			return
		end
		killed = true
		if ok and obj then
			pcall(obj.kill, obj, 15)
		end
	end
	if not ok then
		vim.schedule(function()
			if opts.on_exit then
				opts.on_exit(-1)
			end
		end)
	end
	return handle
end

--- Repository root for a directory (async).
---@param dir string
---@param cb fun(root: string|nil)
function M.toplevel(dir, cb)
	M.run(nil, { "-C", dir, "rev-parse", "--show-toplevel" }, {}, function(res)
		if res.code ~= 0 then
			return cb(nil)
		end
		local root = vim.trim(res.stdout)
		cb(root ~= "" and (uv.fs_realpath(root) or root) or nil)
	end)
end

--- Read a working-tree file asynchronously. `cb(content|nil, size|nil)`; content is
--- nil when the file is missing or larger than `max_bytes` (size still reported).
---@param path string absolute
---@param max_bytes integer
---@param cb fun(content: string|nil, size: integer|nil)
function M.read_file(path, max_bytes, cb)
	uv.fs_open(path, "r", 438, function(err, fd)
		if err or not fd then
			return vim.schedule(function()
				cb(nil, nil)
			end)
		end
		uv.fs_fstat(fd, function(serr, st)
			if serr or not st then
				uv.fs_close(fd)
				return vim.schedule(function()
					cb(nil, nil)
				end)
			end
			if st.size > max_bytes then
				uv.fs_close(fd)
				return vim.schedule(function()
					cb(nil, st.size)
				end)
			end
			uv.fs_read(fd, st.size, 0, function(rerr, data)
				uv.fs_close(fd)
				vim.schedule(function()
					cb(not rerr and data or nil, st.size)
				end)
			end)
		end)
	end)
end

----------------------------------------------------------------------------------------
-- cat-file --batch -Z
----------------------------------------------------------------------------------------

---@class DVCatFile
---@field private root string
local CatFile = {}
CatFile.__index = CatFile

--- One long-running `git cat-file --batch -Z` for `root`. Started on first request.
---@param root string
---@return DVCatFile
function M.catfile(root)
	return setmetatable({ root = root, queue = {}, buf = "", proc = nil, stopped = false }, CatFile)
end

function CatFile:_start()
	if self.proc or self.stopped then
		return
	end
	local this = self
	local ok, obj = pcall(M.system, M.argv(self.root, { "cat-file", "--batch", "-Z" }), {
		env = M.env(),
		stdin = true,
		text = false,
		stdout = function(_, data)
			if data then
				vim.schedule(function()
					this:_feed(data)
				end)
			end
		end,
	}, function()
		vim.schedule(function()
			this:_died()
		end)
	end)
	if ok then
		self.proc = obj
	else
		self:_died()
	end
end

-- Process ended (or failed to start): answer everything pending with nil.
function CatFile:_died()
	self.proc = nil
	self.buf = ""
	local q = self.queue
	self.queue = {}
	for _, item in ipairs(q) do
		pcall(item.cb, nil)
	end
end

function CatFile:_feed(data)
	self.buf = self.buf .. data
	while #self.queue > 0 do
		local item = self.queue[1]
		if not item.size then
			local nul = self.buf:find("\0", 1, true)
			if not nul then
				return
			end
			local header = self.buf:sub(1, nul - 1)
			self.buf = self.buf:sub(nul + 1)
			local size = header:match("^%x+ %S+ (%d+)$")
			if not size then -- "<spec> missing" / "ambiguous"
				table.remove(self.queue, 1)
				pcall(item.cb, nil)
				goto continue
			end
			item.size = tonumber(size)
		end
		if #self.buf < item.size + 1 then
			return
		end
		do
			local content = self.buf:sub(1, item.size)
			self.buf = self.buf:sub(item.size + 2) -- skip the trailing NUL
			table.remove(self.queue, 1)
			pcall(item.cb, content)
		end
		::continue::
	end
end

--- Contents of `spec` (e.g. "HEAD:path", ":path", "<sha>:path"); `cb(nil)` when missing.
---@param spec string
---@param cb fun(content: string|nil)
function CatFile:get(spec, cb)
	if self.stopped or spec:find("\0", 1, true) then
		return vim.schedule(function()
			cb(nil)
		end)
	end
	self:_start()
	if not self.proc then
		return vim.schedule(function()
			cb(nil)
		end)
	end
	self.queue[#self.queue + 1] = { cb = cb }
	local ok = pcall(self.proc.write, self.proc, spec .. "\0")
	if not ok then
		self:_died()
	end
end

--- Stop the process; pending requests get nil.
function CatFile:stop()
	self.stopped = true
	local proc = self.proc
	self.proc = nil
	if proc then
		pcall(proc.write, proc, nil)
		pcall(proc.kill, proc, 15)
	end
	self:_died()
end

return M

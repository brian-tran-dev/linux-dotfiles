-- Runs `git blame --porcelain` asynchronously and parses the result.
local util = require("pack_local.util")
local cache = require("pack_local.cache")
local format = require("git_lens.format")

local M = {}

---@class GitLensBlame
---@field lines string[] sha per buffer line (1-based)
---@field commits table<string, { author?: string, time?: integer, summary?: string }>

--- Parse porcelain output.
---@param stdout string
---@return GitLensBlame
function M.parse(stdout)
	local lines, commits = {}, {}
	local cur
	for _, l in ipairs(vim.split(stdout, "\n", { plain = true })) do
		local first = l:sub(1, 1)
		if first == "\t" or l == "" then
			-- content line / trailing newline
		else
			local sha, final = l:match("^(%x+) %d+ (%d+)")
			if sha and #sha == 40 then
				cur = sha
				commits[sha] = commits[sha] or {}
				lines[tonumber(final)] = sha
			elseif cur then
				local key, val = l:match("^(%S+) ?(.*)$")
				local c = commits[cur]
				if key == "author" then
					c.author = util.sanitize(val)
				elseif key == "author-time" then
					c.time = tonumber(val)
				elseif key == "summary" then
					c.summary = util.sanitize(val)
				end
			end
		end
	end
	-- git reports uncommitted lines with a zero sha; drop its fake metadata.
	commits[format.ZERO] = nil
	return { lines = lines, commits = commits }
end

--- Compact serialization for the disk cache (run-length encoded lines).
---@param b GitLensBlame
---@return string
function M.encode(b)
	local shas, index, rle = {}, {}, {}
	local prev, count = nil, 0
	for i = 1, #b.lines do
		local s = b.lines[i] or format.ZERO
		if not index[s] then
			shas[#shas + 1] = s
			index[s] = #shas
		end
		if s == prev then
			count = count + 1
		else
			if prev then
				rle[#rle + 1] = { index[prev], count }
			end
			prev, count = s, 1
		end
	end
	if prev then
		rle[#rle + 1] = { index[prev], count }
	end
	return vim.json.encode({ v = 1, shas = shas, rle = rle, commits = b.commits })
end

---@param data string
---@return GitLensBlame|nil
function M.decode(data)
	local ok, t = pcall(vim.json.decode, data)
	if not ok or type(t) ~= "table" or t.v ~= 1 then
		return nil
	end
	local lines = {}
	for _, run in ipairs(t.rle) do
		local s = t.shas[run[1]]
		for _ = 1, run[2] do
			lines[#lines + 1] = s
		end
	end
	return { lines = lines, commits = t.commits or {} }
end

--- Find repo root and HEAD for a file's directory. Callback runs on the main loop.
---@param dir string
---@param cb fun(root: string|nil, head: string|nil)
function M.repo_info(dir, cb)
	vim.system({ "git", "-C", dir, "rev-parse", "--show-toplevel", "HEAD" }, { text = true }, function(res)
		vim.schedule(function()
			if res.code ~= 0 then
				return cb(nil, nil)
			end
			local out = vim.split(vim.trim(res.stdout), "\n", { plain = true })
			cb(out[1], out[2])
		end)
	end)
end

---@class GitLensBlameOpts
---@field file string absolute path
---@field content string buffer contents
---@field cache_threshold_ms integer

--- Blame a file using the given (possibly unsaved) contents.
---@param opts GitLensBlameOpts
---@param cb fun(result: GitLensBlame|nil)
function M.run(opts, cb)
	local dir = vim.fs.dirname(opts.file)
	M.repo_info(dir, function(root, head)
		if not root or not head then
			return cb(nil)
		end
		local real = vim.uv.fs_realpath(opts.file) or opts.file
		local rel = vim.fs.relpath(root, real) or real
		local key = vim.fn.sha256(head .. "\0" .. rel .. "\0" .. vim.fn.sha256(opts.content))
		local cached = cache.read("git-lens", key)
		if cached then
			local b = M.decode(cached)
			if b then
				return cb(b)
			end
		end
		local start = vim.uv.hrtime()
		vim.system(
			{ "git", "-C", root, "blame", "--porcelain", "--contents", "-", "--", rel },
			{ text = true, stdin = opts.content },
			function(res)
				local ms = (vim.uv.hrtime() - start) / 1e6
				vim.schedule(function()
					if res.code ~= 0 then
						return cb(nil)
					end
					local b = M.parse(res.stdout)
					if ms > opts.cache_threshold_ms then
						cache.write("git-lens", key, M.encode(b))
					end
					cb(b)
				end)
			end
		)
	end)
end

return M

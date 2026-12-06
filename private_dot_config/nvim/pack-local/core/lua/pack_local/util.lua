-- Small helpers shared by pack-local plugins.
local M = {}

--- Remove terminal escape sequences and control characters (keeps tab and newline).
--- Use on any untrusted text before showing it (git output, LSP replies, etc).
---@param s string
---@return string
function M.sanitize(s)
	-- Fast path: most text has no control characters at all.
	if not s:find("[%z\1-\8\11-\31\127]") then
		return s
	end
	s = s:gsub("\27%[[%d;?]*[%a@`]", "") -- CSI sequences
	s = s:gsub("\27%][^\7\27]*\7", "") -- OSC ... BEL
	s = s:gsub("\27%][^\27]*\27\\", "") -- OSC ... ST
	s = s:gsub("[%z\1-\8\11-\31\127]", "") -- other control chars
	return s
end

--- Trailing-edge debounce. Returns a function that delays `fn` by `ms`.
--- `close()` must be called when the owner goes away: libuv keeps an open timer
--- (and everything its callback captures) alive until it is closed.
---@param ms integer
---@param fn function
---@return function call, function cancel, function close
function M.debounce(ms, fn)
	local timer = vim.uv.new_timer()
	local args
	local closed = false
	local function call(...)
		if closed then
			return
		end
		args = { n = select("#", ...), ... }
		timer:stop()
		timer:start(ms, 0, function()
			vim.schedule(function()
				if not closed then
					fn(unpack(args, 1, args.n))
				end
			end)
		end)
	end
	local function cancel()
		if not closed then
			timer:stop()
		end
	end
	local function close()
		if closed then
			return
		end
		closed = true
		args = nil
		timer:stop()
		if not timer:is_closing() then
			timer:close()
		end
	end
	return call, cancel, close
end

return M

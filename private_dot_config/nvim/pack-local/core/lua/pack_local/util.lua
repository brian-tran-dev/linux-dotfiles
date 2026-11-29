-- Small helpers shared by pack-local plugins.
local M = {}

--- Remove terminal escape sequences and control characters (keeps tab and newline).
--- Use on any untrusted text before showing it (git output, LSP replies, etc).
---@param s string
---@return string
function M.sanitize(s)
	s = s:gsub("\27%[[%d;?]*[%a@`]", "") -- CSI sequences
	s = s:gsub("\27%][^\7\27]*\7", "") -- OSC ... BEL
	s = s:gsub("\27%][^\27]*\27\\", "") -- OSC ... ST
	s = s:gsub("[%z\1-\8\11-\31\127]", "") -- other control chars
	return s
end

--- Trailing-edge debounce. Returns a function that delays `fn` by `ms`.
---@param ms integer
---@param fn function
---@return function call, function cancel
function M.debounce(ms, fn)
	local timer = vim.uv.new_timer()
	local args
	local function call(...)
		args = { n = select("#", ...), ... }
		timer:stop()
		timer:start(ms, 0, function()
			vim.schedule(function()
				fn(unpack(args, 1, args.n))
			end)
		end)
	end
	local function cancel()
		timer:stop()
	end
	return call, cancel
end

return M

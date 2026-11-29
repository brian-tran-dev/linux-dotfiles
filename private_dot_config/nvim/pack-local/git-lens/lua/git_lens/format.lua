-- Turns blame commit info into display text.
local M = {}

M.ZERO = string.rep("0", 40)

local function plural(n, unit)
	return ("%d %s%s ago"):format(n, unit, n == 1 and "" or "s")
end

--- Human readable relative time ("3 days ago").
---@param t integer unix seconds
---@param now? integer
---@return string
function M.relative(t, now)
	now = now or os.time()
	local d = now - t
	if d < 45 then
		return "just now"
	elseif d < 3600 then
		return plural(math.max(1, math.floor(d / 60 + 0.5)), "minute")
	elseif d < 86400 then
		return plural(math.floor(d / 3600 + 0.5), "hour")
	elseif d < 2 * 86400 then
		return "yesterday"
	elseif d < 7 * 86400 then
		return plural(math.floor(d / 86400), "day")
	elseif d < 30 * 86400 then
		return plural(math.floor(d / (7 * 86400)), "week")
	elseif d < 365 * 86400 then
		return plural(math.max(1, math.floor(d / (30 * 86400))), "month")
	end
	return plural(math.floor(d / (365 * 86400)), "year")
end

--- Display text for a commit.
---@param sha string
---@param commit? { author?: string, time?: integer, summary?: string }
---@return string
function M.text(sha, commit)
	if sha == M.ZERO or not commit then
		return "You • Uncommitted changes"
	end
	local author = commit.author or "Unknown"
	local when = commit.time and M.relative(commit.time) or "unknown time"
	local summary = commit.summary or ""
	return ("%s, %s • %s"):format(author, when, summary)
end

return M

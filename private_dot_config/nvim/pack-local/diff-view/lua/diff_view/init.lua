-- diff-view: git diff, conflict and file-history views (VSCode-like single view,
-- JetBrains-like multi-panel view). setup() only defines the global commands,
-- abbreviations and highlight defaults; everything else loads on first use.
-- Specs: pack-local/diff-view/specs/index.md
local api = vim.api

local M = {}

local function session()
	return require("diff_view.session")
end

local GLOBAL = {
	{ "diffCommit", "DiffCommit" },
	{ "diffConflict", "DiffConflict" },
	{ "diffLog", "DiffLog" },
	{ "diffToggle", "DiffToggle" },
}

---@param opts? table
function M.setup(opts)
	require("diff_view.config").setup(opts)
	require("diff_view.highlights").setup()
	local cmd = api.nvim_create_user_command
	-- :diffCommit [work|now]: the comparison to start on; work (the default) = the
	-- uncommitted changes, now = HEAD against its parent (:dnow and :dwork only exist
	-- once a session is up, which happens asynchronously)
	cmd("DiffCommit", function(a)
		if a.args == "" or a.args == "work" then
			return session().start("commit")
		elseif a.args == "now" then
			return session().start("commit", { comparison = { mode = "now" } })
		end
		vim.notify("Usage: :diffCommit [work|now]", vim.log.levels.WARN, { title = "diff-view" })
	end, {
		nargs = "?",
		complete = function()
			return { "work", "now" }
		end,
		desc = "diff-view: review changes (work: uncommitted, the default; now: HEAD against its parent)",
	})
	cmd("DiffConflict", function()
		session().start("conflict")
	end, { desc = "diff-view: resolve conflicts" })
	cmd("DiffLog", function()
		session().start("log")
	end, { desc = "diff-view: history of the current file" })
	cmd("DiffToggle", function()
		session().toggle()
	end, { desc = "diff-view: hide / restore the session" })
	cmd("DiffViewBuild", function()
		require("diff_view.build").build()
	end, { desc = "diff-view: build the Rust core (offline)" })
	cmd("DiffViewInfo", function()
		vim.notify(table.concat(session().describe(), "\n"), vim.log.levels.INFO, { title = "diff-view" })
	end, { desc = "diff-view: backend and session state" })
	local keys = require("diff_view.keys")
	for _, c in ipairs(GLOBAL) do
		keys.abbrev(c[1], c[2])
	end
end

return M

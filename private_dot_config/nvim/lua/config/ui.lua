-- Built-in ui2: replaces noice.nvim for messages and the command line.
-- Messages go to a small ephemeral window (fits cmdheight=0); :messages opens the pager.
require("vim._core.ui2").enable({
	msg = {
		targets = "msg",
		msg = { timeout = 4000 },
	},
})

-- LSP progress: core does not display $/progress, so forward it as native
-- progress messages (nvim_echo kind="progress"), which ui2 renders.
local progress_ids = {} ---@type table<string, integer>

vim.api.nvim_create_autocmd("LspProgress", {
	group = vim.api.nvim_create_augroup("config_lsp_progress", { clear = true }),
	callback = function(ev)
		local value = ev.data.params.value
		if type(value) ~= "table" or not value.kind then
			return
		end
		local client = vim.lsp.get_client_by_id(ev.data.client_id)
		local key = ev.data.client_id .. ":" .. tostring(ev.data.params.token)
		local name = client and client.name or "LSP"
		-- Core keeps value.title filled in for "report"/"end" from the "begin" message.
		local text = table.concat(
			vim.tbl_filter(function(s)
				return type(s) == "string" and s ~= ""
			end, { value.title, value.message }),
			" "
		)
		local done = value.kind == "end"
		local id = vim.api.nvim_echo({ { text ~= "" and text or name } }, false, {
			id = progress_ids[key],
			kind = "progress",
			status = done and "success" or "running",
			percent = value.percentage,
			source = name,
			title = name,
		})
		progress_ids[key] = (not done) and id or nil
	end,
})

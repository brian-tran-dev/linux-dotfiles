-- User commands (created from plugin/ at startup and again by setup(); idempotent).
local M = {}

function M.create()
	local cmd = vim.api.nvim_create_user_command
	cmd("MdRenderToggle", function()
		require("md_render").toggle()
	end, { desc = "Toggle markdown rendering" })

	cmd("MdRenderBuild", function()
		require("md_render.build").build()
	end, { desc = "Build the md-render Rust core (offline)" })

	cmd("MdRenderInfo", function()
		local backend = require("md_render.backend")
		vim.notify(("md-render: %s, backend=%s, lib=%s"):format(
			require("md_render").is_enabled() and "enabled" or "disabled",
			backend.name(),
			vim.uv.fs_stat(backend.lib_path) and backend.lib_path or "not built"
		))
	end, { desc = "Show md-render status" })
end

return M

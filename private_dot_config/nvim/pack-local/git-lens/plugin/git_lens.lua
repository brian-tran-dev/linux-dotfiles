vim.api.nvim_create_user_command("GitLensToggle", function()
	require("git_lens").toggle()
end, { desc = "Toggle git blame virtual lines" })

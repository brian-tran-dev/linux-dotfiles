local api = vim.api

vim.diagnostic.config({
	virtual_text = true,
	float = {
		scope = "cursor",
		source = true,
		border = "rounded",
		header = "",
	},
})

local d_win = nil

local function close_diagnostic()
	if d_win ~= nil and api.nvim_win_is_valid(d_win) then
		api.nvim_win_close(d_win, false)
		d_win = nil
	end
end

local function focus_diagnostic(cb)
	if d_win == nil then
		return
	end

	api.nvim_set_current_win(d_win)
	local buf = api.nvim_get_current_buf()
	vim.keymap.set({ "n", "i", "v" }, "q", close_diagnostic, { noremap = true, buffer = buf })
	vim.keymap.set({ "n", "i", "v" }, "<c-c>", close_diagnostic, { noremap = true, buffer = buf })
	vim.keymap.set("n", "<Esc>", close_diagnostic, { noremap = true, buffer = buf })
	cb(buf)
end

local function show_diagnostic(count)
	return function()
		close_diagnostic()

		if count ~= nil then
			-- vim.diagnostic.jump moves the cursor and returns the diagnostic (nil if none).
			if vim.diagnostic.jump({ count = count }) == nil then
				return
			end
		end

		_, d_win = vim.diagnostic.open_float()

		focus_diagnostic(function(buf)
			vim.keymap.set( "n", "<leader>dn", show_diagnostic(1), { desc = "Next diagnostic", buffer = buf })
			vim.keymap.set( "n", "<leader>dp", show_diagnostic(-1), { desc = "Previous diagnostic", buffer = buf })
			vim.keymap.set( "n", "<leader>ds", "<nop>", { desc = "", buffer = buf })
		end)
	end
end

vim.keymap.set("n", "<leader>dn", show_diagnostic(1), { desc = "Next diagnostic" })
vim.keymap.set("n", "<leader>dp", show_diagnostic(-1), { desc = "Previous diagnostic" })
vim.keymap.set("n", "<leader>ds", show_diagnostic(nil), { desc = "Show diagnostic" })


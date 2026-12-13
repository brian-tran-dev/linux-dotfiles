-- pencil mode
vim.g['pencil#wrapModeDefault'] = 'soft'
vim.keymap.set(
	"n", "<leader>.tp",
	function()
		vim.cmd[[ TogglePencil ]]
	end,
	{ desc = "Toggle Writer(Pencil) Mode"}
)

vim.cmd[[ PencilSoft ]]

-- Soft wrap in every window the buffer is shown in, not only the one it was loaded
-- in. A buffer loaded without a window (LSP jump, preview, :badd) runs this file in
-- a hidden autocmd window, and a window it is shown in later gets no FileType, so
-- it kept 'nowrap'. BufWinEnter runs with that window current. Only while pencil is
-- in soft mode for the buffer, so <leader>.tp (TogglePencil) off stays off.
local buf = vim.api.nvim_get_current_buf()
local group = vim.api.nvim_create_augroup("markdown_soft_wrap", { clear = false })
vim.api.nvim_clear_autocmds({ group = group, buffer = buf })
vim.api.nvim_create_autocmd("BufWinEnter", {
	group = group,
	buffer = buf,
	desc = "Soft wrap (PencilSoft) in each window showing this markdown buffer",
	callback = function()
		if vim.b[buf].pencil_wrap_mode == 2 and not (vim.wo.wrap and vim.wo.linebreak) then
			vim.cmd[[ PencilSoft ]]
		end
	end,
})

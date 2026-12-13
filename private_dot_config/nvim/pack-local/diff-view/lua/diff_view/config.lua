-- Options for diff-view (see specs/highlights-options.md).
local M = {}

M.defaults = {
	default_view = "single", -- "single" | "multiple"
	side_width = 35,
	preview_debounce_ms = 60,
	edit_debounce_ms = 120,
	refresh_debounce_ms = 200,
	cache_mb = 32,
	max_file_mb = 10,
	word_diff_max_lines = 1000,
	max_cost = 4096,
	flatten_dirs = true,
	icons = true,
	title_max_lines = 3, -- panel titles wrap onto up to this many rows, then shorten in the middle
	-- files of these filetypes soft-wrap in both views (wrap, linebreak, breakindent,
	-- nolist, as vim-pencil's soft mode); other files: nowrap in the multi view
	wrap_filetypes = { "markdown" },
	commit_list_max = 5000, -- :dsingle without an argument lists at most this many commits
	search_max_mb = 100, -- <leader>fg reads at most this much text (both sides, all files)
	search_max_results = 5000, -- <leader>fg lists at most this many matching lines
	-- connector gutters: "auto" draws smooth image ribbons when the terminal supports
	-- Kitty graphics (Kitty, Ghostty, herdr in those; tmux with allow-passthrough),
	-- else block characters; "kitty" / "cells" force one
	connector_renderer = "auto",
	kitty_cell_px = nil, -- { w, h }: cell size in pixels when the terminal does not report it
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
	if M.options.default_view ~= "single" and M.options.default_view ~= "multiple" then
		M.options.default_view = "single"
	end
	local r = M.options.connector_renderer
	if r ~= "auto" and r ~= "kitty" and r ~= "cells" then
		M.options.connector_renderer = "auto"
	end
	return M.options
end

return M

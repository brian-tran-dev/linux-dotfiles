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
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
	if M.options.default_view ~= "single" and M.options.default_view ~= "multiple" then
		M.options.default_view = "single"
	end
	return M.options
end

return M

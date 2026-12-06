-- Default options for pretty_hover. Tag names are matched without the leading
-- `@`/`\` and without surrounding `*` (JSDoc-rendered `*@param*` also matches).
local M = {}

M.defaults = {
	-- `@class Foo` -> `### Foo`
	header = { tags = { "class" }, styler = "###" },
	-- `@brief text` -> `**text**`
	line = { tags = { "brief" }, styler = "**" },
	-- `@li item` -> `- item`
	listing = { tags = { "li" }, styler = "-" },
	-- `@ref word` -> `**word**` (or `` `word` `` inside a bold/brief line)
	references = { tags = { "ref", "c", "name", "a" }, styler = { "**", "`" } },
	-- Grouped sections: first occurrence inserts `---` and a bold title.
	group = {
		tags = {
			Parameters = { "param" },
			Types = { "tparam" },
			See = { "see" },
			["Return Value"] = { "retval" },
		},
		styler = "`",
	},
	code = { start = { "code" }, ending = { "endcode" } },
	return_statement = { "return", "returns" },
	-- Highlighted keyword lines. Only the keyword itself is colored unless `line = true`.
	hl = {
		error = { color = "#DC2626", tags = { "error", "bug" }, line = false },
		warning = { color = "#FBBF24", tags = { "warning", "thread_safety", "throw", "throws" }, line = false },
		info = { color = "#4FC1FF", tags = { "remark", "note", "notes" }, line = false },
	},

	-- Ask every attached client that supports hover and merge the answers.
	multi_server = true,
	-- Show the hover this many ms after the first non-empty reply, even if other
	-- servers have not answered yet (their requests are cancelled, late replies are
	-- ignored). `false` = always wait for every server.
	deadline_ms = 300,
	border = "rounded",
	wrap = true,
	max_width = nil, -- nil = width of the current window
	max_height = nil, -- nil = no limit
	-- Show the number under the cursor in other bases when no hover is available.
	number_formats = true,
}

---@type table
M.options = vim.deepcopy(M.defaults)

---@param opts? table
function M.set(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
	return M.options
end

return M

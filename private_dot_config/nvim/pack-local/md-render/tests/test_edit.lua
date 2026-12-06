-- Edits re-layout tables after the debounce; the cursor line shows raw text (anti-conceal).
local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local md = require("md_render")
local api = vim.api
local failures = {}
local function check(c, m) if not c then failures[#failures + 1] = m end end

vim.cmd("enew")
local buf = api.nvim_get_current_buf()
api.nvim_buf_set_lines(buf, 0, -1, false, { "# Title", "", "| a | b |", "|---|---|", "| 1 | 2 |", "", "- [ ] task [l](u)" })
vim.bo[buf].filetype = "markdown"
vim.treesitter.start(buf, "markdown")
md.setup({ debounce_ms = 50 })
md.attach(buf)
local ns = require("md_render.render").ns
local st = md.state(buf)

local function pads(row)
  local out = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
    if m[4].virt_text_pos == "inline" then out[#out + 1] = m[3] .. ":" .. m[4].virt_text[1][1] end
  end
  return table.concat(out, ",")
end
local function has_overlay(row)
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
    if m[4].virt_text_pos == "overlay" then return true end
  end
  return false
end

-- cursor starts on row 0 (heading) -> raw
check(not has_overlay(0), "heading under cursor is raw")
-- move cursor to the task line -> heading gets its icon back, task line raw
api.nvim_win_set_cursor(0, { 7, 0 })
api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
check(has_overlay(0), "heading rendered after cursor leaves")
check(pads(6) == "", "task line under cursor has no icons: " .. pads(6))

-- widen a cell; after the debounce the other rows are padded to match
-- (the change reaches md-render through nvim_buf_attach's on_lines, no autocmd needed)
api.nvim_buf_set_lines(buf, 4, 5, false, { "| 1 | a much longer cell |" })
check(st.dirty ~= nil, "edit marks the scan dirty")
vim.wait(1000, function() return st.dirty == nil end, 10)
check(st.dirty == nil, "rescanned after debounce")
check(st.stats.incremental == 1 and st.stats.full == 1, "one incremental update: " .. vim.inspect(st.stats))
-- " a much longer cell " is 20 cells wide, " b " is 3 -> 17 cells of padding, right after "b"
check(pads(2) == "7:" .. string.rep("_", 17), "header padded to new width: " .. pads(2))
check(pads(3) == "8:" .. string.rep("-", 17), "delimiter padded with dashes: " .. pads(3))

-- 'concealcursor' = "c" (vim-pencil sets this): normal mode is not concealed,
-- so the cursor line must still be raw (no inline checkbox icon next to "- [ ]").
vim.wo.concealcursor = "c"
api.nvim_win_set_cursor(0, { 1, 0 })
api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
api.nvim_win_set_cursor(0, { 7, 0 })
api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
check(pads(6) == "", "concealcursor=c: task line under cursor has no icons: " .. pads(6))
-- 'concealcursor' containing "n": the cursor line is concealed, so it is rendered normally.
vim.wo.concealcursor = "n"
api.nvim_exec_autocmds("OptionSet", { pattern = "concealcursor" })
check(pads(6) ~= "", "concealcursor=n: task line under cursor keeps its icons")

for _, f in ipairs(failures) do print("FAIL " .. f) end
print(("edit: %d failures"):format(#failures))
if #failures > 0 then os.exit(1) end

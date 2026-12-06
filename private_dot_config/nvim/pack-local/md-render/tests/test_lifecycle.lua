-- Buffer lifecycle: edits are seen through nvim_buf_attach (no autocmds needed), a write
-- does not make the scan look stale, reloads and unloads re-attach cleanly, and detached
-- states (closed buffers, hover floats) are freed together with their timers.
local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local md = require("md_render")
local api = vim.api
local ns = require("md_render.render").ns
local K = require("md_render.scan").K
vim.o.columns, vim.o.lines = 100, 30

local failures = {}
local function check(c, m) if not c then failures[#failures + 1] = m end end

local tmpdir = vim.fn.tempname()
vim.fn.mkdir(tmpdir, "p")
local file = tmpdir .. "/doc.md"

local function doc(n, title)
  local t = { "# " .. title, "" }
  for i = 1, n do t[#t + 1] = (i % 4 == 0) and "" or ("## Section " .. i) end
  return t
end
local function nmarks(buf, a, b)
  return #api.nvim_buf_get_extmarks(buf, ns, { a, 0 }, { b, -1 }, {})
end
local function wait_attached(buf, old)
  vim.wait(1000, function() local st = md.state(buf); return st ~= nil and st ~= old and st.dirty == nil end, 5)
  return md.state(buf)
end

md.setup({ debounce_ms = 30, margin = 5, anti_conceal = false })
vim.fn.writefile(doc(300, "One"), file)
vim.cmd("edit " .. vim.fn.fnameescape(file))
local buf = api.nvim_get_current_buf()
local st = wait_attached(buf) -- FileType from :edit attaches (scheduled)
check(st ~= nil, "attached on FileType")

-- 1. edit, :w, then rows that were never rendered must still render
api.nvim_buf_set_lines(buf, 0, 1, false, { "# One edited" })
vim.wait(1000, function() return st.dirty == nil end, 5)
check(st.dirty == nil, "edit seen and re-scanned without TextChanged")
vim.cmd("silent write")
check(st.dirty == nil, ":w does not mark the scan dirty")
check(nmarks(buf, 250, 260) == 0, "rows far below not rendered yet")
api.nvim_win_set_cursor(0, { 255, 0 })
vim.fn.winrestview({ topline = 250 })
md._render_visible(buf) -- what WinScrolled does
check(nmarks(buf, 250, 260) > 0, "rows scrolled into view after :w are rendered")

-- 2. undo is an edit like any other
api.nvim_buf_set_lines(buf, 260, 261, false, { "plain text now" })
vim.wait(1000, function() return st.dirty == nil end, 5)
vim.cmd("silent undo")
check(st.dirty ~= nil, "undo marks the scan dirty")
vim.wait(1000, function() return st.dirty == nil end, 5)
check(st.info[260 * 4 + 1] == K.HEADING, "undo re-scanned (row 260 is a heading again)")

-- 3. external change + :checktime (autoread): on_reload -> full re-scan, same state
vim.cmd("silent write") -- autoread only reloads unmodified buffers
vim.o.autoread = true
vim.fn.writefile({ "| a | b |", "|---|---|", "| 1 | 22 |", "", "text" }, file)
vim.uv.fs_utime(file, os.time() + 5, os.time() + 5)
vim.cmd("checktime")
vim.wait(1000, function() return md.state(buf) and md.state(buf).dirty == nil and md.state(buf).info[1] == K.TABLE end, 5)
check(md.state(buf) and md.state(buf).info[1] == K.TABLE, "checktime reload re-scanned")
api.nvim_win_set_cursor(0, { 5, 0 })
md._render_visible(buf)
check(nmarks(buf, 0, 1) > 0, "reloaded table rendered")

-- 4. external change + :e! : Neovim detaches buffer callbacks, FileType attaches again
st = md.state(buf)
vim.fn.writefile(doc(50, "Two"), file)
vim.cmd("silent edit!")
local st2 = wait_attached(buf, st)
check(st2 ~= nil and st2 ~= st, ":e! re-attached with a new state")
check(st2 and st2.info[1] == K.HEADING and st2.n == 52, ":e! re-scanned the new text")
check(nmarks(buf, 0, 0) > 0, ":e! rendered")
api.nvim_buf_set_lines(buf, 10, 11, false, { "> quote" })
vim.wait(1000, function() return st2.dirty == nil and st2.info[10 * 4 + 1] == K.QUOTE end, 5)
check(st2.info[10 * 4 + 1] == K.QUOTE, "edits after :e! are tracked")

-- 5. unload + reload: detached on unload, attached again when loaded
vim.cmd("silent write")
vim.cmd("enew")
vim.cmd("bunload " .. buf)
check(md.state(buf) == nil, "unloaded buffer detached")
vim.cmd("buffer " .. buf)
local st3 = wait_attached(buf, st2)
check(st3 ~= nil, "reloaded buffer attached again")
check(nmarks(buf, 0, 0) > 0, "reloaded buffer rendered")

-- 6. leak: states of detached buffers are collected and their timers closed
local function open_handles()
  local n = 0
  vim.uv.walk(function(hd) if not hd:is_closing() then n = n + 1 end end)
  return n
end
vim.cmd("enew")
vim.wait(20)
local base = open_handles()
local weak, created = setmetatable({}, { __mode = "v" }), 0
for i = 1, 120 do
  local b = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(b, 0, -1, false, { "# t", "", "- [ ] x", "| a |", "|---|" })
  vim.bo[b].filetype = "markdown" -- attaches through md-render's FileType autocmd (scheduled)
  vim.wait(200, function() return md.state(b) ~= nil end, 1)
  local s = md.state(b)
  if s then created = created + 1 end
  weak[i] = s
  api.nvim_buf_set_lines(b, 0, 1, false, { "# edited" }) -- arms the debounce timer
  if i % 3 == 0 then
    api.nvim_buf_delete(b, { force = true }) -- wipe (BufWipeout + on_detach)
  elseif i % 3 == 1 then
    -- buffer stays, no longer markdown: detached; its on_lines callback only holds a token
    vim.bo[b].filetype = "text"
    api.nvim_buf_set_lines(b, 0, 1, false, { "# edited again" }) -- callback returns true
  else
    -- LSP-hover-like float: scratch markdown buffer wiped when the float closes
    vim.bo[b].bufhidden = "wipe"
    local w = api.nvim_open_win(b, false, { relative = "editor", row = 1, col = 1, width = 20, height = 4 })
    api.nvim_win_close(w, true)
  end
end
vim.wait(50) -- let libuv run the close callbacks
collectgarbage("collect")
collectgarbage("collect")
local alive = 0
for _ in pairs(weak) do alive = alive + 1 end
check(created == 120, "120 states created: " .. created)
check(alive == 0, ("detached states still referenced: %d of 120"):format(alive))
check(open_handles() <= base, ("uv handles leaked: %d open, %d before"):format(open_handles(), base))

vim.fn.delete(tmpdir, "rf")
for _, f in ipairs(failures) do print("FAIL " .. f) end
print(("lifecycle: %d failures"):format(#failures))
if #failures > 0 then os.exit(1) end

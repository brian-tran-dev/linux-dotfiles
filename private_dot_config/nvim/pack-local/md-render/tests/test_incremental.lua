-- Incremental re-scan == full scan, and incremental rendering == fresh full render.
--   * targeted cases: locality of the re-scan, fences, front matter, end of buffer
--   * randomized: thousands of edit rounds per backend (rust, lua); after each round the
--     incrementally maintained scan must equal a full scan of the buffer, and the marks
--     of the visible rows must equal those of a fresh full render of the same text.
local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local backend = require("md_render.backend")
local md = require("md_render")
local api = vim.api
local ns = require("md_render.render").ns
vim.o.columns, vim.o.lines = 120, 50

local failures = {}
local function check(c, m)
  if not c then failures[#failures + 1] = m end
  return c
end

local ROUNDS = tonumber(_G.arg[1]) or 2500

local function all_lines(buf) return api.nvim_buf_get_lines(buf, 0, -1, false) end

local function scan_equal(buf, label)
  local st = md.state(buf)
  local lines = all_lines(buf)
  local want = backend.scan(lines)
  if st.n ~= #lines or #st.info ~= #want then
    return check(false, ("%s: n=%s/%d, #info=%d/%d"):format(label, tostring(st.n), #lines, #st.info, #want))
  end
  for k = 1, #want do
    if st.info[k] ~= want[k] then
      local row = math.floor((k - 1) / 4)
      return check(false, ("%s: row %d differs: got %s want %s (line %q)"):format(label, row,
        table.concat({ st.info[row * 4 + 1], st.info[row * 4 + 2], st.info[row * 4 + 3], st.info[row * 4 + 4] }, ","),
        table.concat({ want[row * 4 + 1], want[row * 4 + 2], want[row * 4 + 3], want[row * 4 + 4] }, ","), lines[row + 1]))
    end
  end
  return true
end

-- Normalized marks of rows [first, last].
local KEYS = { "virt_text", "virt_text_pos", "line_hl_group", "conceal", "end_row", "end_col", "hl_group" }
local function marks(buf, first, last)
  local out = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, { first, 0 }, { last, -1 }, { details = true })) do
    local d = { m[2], m[3] }
    for _, k in ipairs(KEYS) do d[#d + 1] = vim.inspect(m[4][k]) end
    out[#out + 1] = table.concat(d, "|")
  end
  table.sort(out)
  return out
end

------------------------------------------------------------------------------------------
-- Setup: window 1 shows A (incremental), window 2 shows B (reference)
------------------------------------------------------------------------------------------
md.setup({ debounce_ms = 1000000, margin = 8 })
local function new_buf(win)
  local buf = api.nvim_create_buf(true, false)
  api.nvim_win_set_buf(win, buf)
  vim.bo[buf].filetype = "markdown" -- runtime ftplugin starts treesitter: concealed widths
  vim.wo[win].wrap = false
  return buf
end
vim.cmd("split")
local wins = api.nvim_tabpage_list_wins(0)
local win_a, win_b = wins[1], wins[2]
api.nvim_win_set_height(win_a, 20)
api.nvim_win_set_height(win_b, 20)
local A, B = new_buf(win_a), new_buf(win_b)
api.nvim_set_current_win(win_a)

local function attach_both()
  md.detach(A); md.detach(B)
  md.attach(A); md.attach(B)
end

--- Render A incrementally (window 1 current) and B from scratch (window 2 current, same
--- view), then compare the scan and the marks of the rows both render.
local function compare(label)
  api.nvim_set_current_win(win_a)
  md._flush(A)
  local ok = scan_equal(A, label)
  local lines = all_lines(A)
  api.nvim_buf_set_lines(B, 0, -1, false, lines)
  local view = api.nvim_win_call(win_a, vim.fn.winsaveview)
  api.nvim_set_current_win(win_b)
  api.nvim_win_call(win_b, function() vim.fn.winrestview(view) end)
  md._rescan(B)
  api.nvim_set_current_win(win_a)
  local function range(win, buf)
    local top = vim.fn.line("w0", win) - 1
    local bot = vim.fn.line("w$", win) - 1
    return math.max(0, top - 8), math.min(api.nvim_buf_line_count(buf) - 1, bot + 8)
  end
  local a1, a2 = range(win_a, A)
  local b1, b2 = range(win_b, B)
  local first, last = math.max(a1, b1), math.min(a2, b2)
  local ma, mb = marks(A, first, last), marks(B, first, last)
  if not vim.deep_equal(ma, mb) then
    local diff = {}
    for i = 1, math.max(#ma, #mb) do
      if ma[i] ~= mb[i] then diff[#diff + 1] = ("  inc: %s\n  ref: %s"):format(tostring(ma[i]), tostring(mb[i])) end
      if #diff >= 3 then break end
    end
    ok = check(false, ("%s: marks differ in rows %d..%d\n%s"):format(label, first, last, table.concat(diff, "\n"))) and ok
  end
  return ok
end

------------------------------------------------------------------------------------------
-- Targeted cases
------------------------------------------------------------------------------------------
local function doc(n)
  local lines = {}
  for i = 1, n do
    local r = i % 10
    lines[i] = (r == 0) and "" or (r == 1) and ("## H" .. i) or (r == 4) and "```lua" or (r == 5) and ("x = " .. i)
      or (r == 6) and "```" or ("text " .. i .. " with **b**")
  end
  return lines
end

for _, name in ipairs({ "rust", "lua" }) do
  backend.force(name)
  local function fresh(lines)
    api.nvim_buf_set_lines(A, 0, -1, false, lines)
    attach_both()
    return md.state(A)
  end

  -- typing in a paragraph re-scans only that line
  local st = fresh(doc(2000))
  api.nvim_win_set_cursor(win_a, { 1003, 0 })
  api.nvim_buf_set_text(A, 1002, 0, 1002, 0, { "abc " })
  compare(name .. " paragraph edit")
  check(st.stats.last and st.stats.last[1] >= 1000 and st.stats.last[2] <= 1006,
    name .. ": paragraph edit re-scans a few rows: " .. vim.inspect(st.stats.last))
  check(st.stats.full == 1, name .. ": no full rescan after attach: " .. vim.inspect(st.stats))

  -- editing inside a long fence restarts inside it (its opener is scanned first)
  local lines = { "# t", "", "```python" }
  for i = 1, 3000 do lines[#lines + 1] = "code " .. i end
  vim.list_extend(lines, { "```", "", "after" })
  st = fresh(lines)
  api.nvim_win_set_cursor(win_a, { 1500, 0 })
  api.nvim_buf_set_lines(A, 1500, 1501, false, { "changed", "and inserted" })
  compare(name .. " fence body edit")
  check(st.stats.last and st.stats.last[1] >= 1490 and st.stats.last[2] <= 1510,
    name .. ": fence body edit is local: " .. vim.inspect(st.stats.last))
  -- opening a fence above the long block flips everything below: still correct
  api.nvim_buf_set_lines(A, 1, 1, false, { "```" })
  compare(name .. " new fence above")
  api.nvim_buf_set_lines(A, 1, 2, false, {})
  compare(name .. " fence removed again")

  -- front matter: a document starting with --- gets its closing line far below
  lines = { "---", "a: 1" }
  for i = 1, 500 do lines[#lines + 1] = (i % 5 == 0) and "" or ("p " .. i) end
  st = fresh(lines)
  check(st.info[1] ~= require("md_render.scan").K.FRONT, name .. ": no front matter yet")
  api.nvim_win_set_cursor(win_a, { 300, 0 })
  api.nvim_buf_set_lines(A, 300, 300, false, { "..." })
  compare(name .. " front matter closed far below")
  check(st.info[1] == require("md_render.scan").K.FRONT, name .. ": front matter now")
  api.nvim_buf_set_lines(A, 300, 301, false, {})
  compare(name .. " front matter close removed")
  api.nvim_buf_set_lines(A, 1, 1, false, { "---" })
  compare(name .. " front matter closed at the top")
  api.nvim_win_set_cursor(win_a, { 10, 0 })
  api.nvim_buf_set_lines(A, 8, 9, false, { "edited below front matter" })
  compare(name .. " edit below front matter")

  -- deleting the last lines, editing the first line, emptying the buffer
  st = fresh(doc(300))
  api.nvim_win_set_cursor(win_a, { 295, 0 })
  vim.cmd("normal! zz")
  api.nvim_buf_set_lines(A, 290, 300, false, {})
  compare(name .. " delete last lines")
  api.nvim_buf_set_lines(A, 0, 1, false, { "| a | b |", "|---|---|" })
  compare(name .. " table at the top")
  api.nvim_buf_set_lines(A, 0, -1, false, { "" })
  compare(name .. " emptied")
  api.nvim_buf_set_lines(A, 0, -1, false, doc(50))
  compare(name .. " refilled")

  -- several separate edits before one update
  st = fresh(doc(1000))
  api.nvim_buf_set_lines(A, 100, 101, false, { "> [!NOTE]", "> body" })
  api.nvim_buf_set_lines(A, 700, 702, false, {})
  api.nvim_buf_set_lines(A, 400, 400, false, { "| x | y |", "|---|---|", "| 1 | 2 |" })
  api.nvim_win_set_cursor(win_a, { 401, 0 })
  compare(name .. " three edits, one update")
end

------------------------------------------------------------------------------------------
-- Randomized rounds
------------------------------------------------------------------------------------------
local pool = {
  "", "", "", "", "",
  "# Heading", "## Sub [l](u)", "### x | y",
  "```", "```lua", "```c", "~~~", "````", "  ```", "```x`y",
  "| a | b |", "|---|---|", "| 1 | 22 |", "|:-:|--:|", "a | b", "| x |", "|---|", "c \\| d", "| **w** | `c|d` |",
  "---", "+++", "...", "***", "___", "title: x",
  "> quote", "> [!NOTE]", "> [!tip] Title", "> > nested", ">",
  "- item", "  - nested", "\t- tab", "1. one", "2) two", "- [ ] task", "- [x] done", "* star",
  "paragraph text with **bold** and [link](u)", "more text", "text | pipe", "![img](a.png)",
  "    indented", "=====",
}
local function rline() return pool[math.random(#pool)] end
local function rlines(k)
  local t = {}
  for i = 1, k do t[i] = rline() end
  return t
end
local function rdoc()
  local t = {}
  if math.random() < 0.3 then t = { "---", "title: t", math.random() < 0.7 and "---" or "x" } end
  for _ = 1, math.random(80, 260) do t[#t + 1] = rline() end
  return t
end

local function random_edit(buf)
  local n = api.nvim_buf_line_count(buf)
  local op = math.random(6)
  -- bias some edits to the top (front matter) and the end
  local at = math.random() < 0.1 and math.random(0, math.min(3, n - 1)) or math.random(0, n - 1)
  if op == 1 then
    api.nvim_buf_set_lines(buf, at, at, false, rlines(math.random(1, 3)))
  elseif op == 2 and n > 1 then
    local k = math.min(math.random(1, 3), n - at)
    if k < n then api.nvim_buf_set_lines(buf, at, at + k, false, {}) end
  elseif op == 3 then
    local k = math.min(math.random(1, 3), n - at)
    api.nvim_buf_set_lines(buf, at, at + k, false, rlines(math.random(1, 4)))
  elseif op == 4 then
    api.nvim_buf_set_lines(buf, at, at + 1, false, { rline() })
  elseif op == 5 then
    -- character edit inside a line
    local line = api.nvim_buf_get_lines(buf, at, at + 1, false)[1]
    local col = math.random(0, #line)
    local ins = ({ "|", "`", "#", " ", "x", "- ", "> ", "```", "\\" })[math.random(9)]
    api.nvim_buf_set_text(buf, at, col, at, col, { ins })
  else
    -- split / join lines
    local line = api.nvim_buf_get_lines(buf, at, at + 1, false)[1]
    if math.random() < 0.5 then
      local col = math.random(0, #line)
      api.nvim_buf_set_text(buf, at, col, at, col, { "", "" })
    elseif at + 1 < n then
      api.nvim_buf_set_text(buf, at, #line, at + 1, 0, { "" })
    end
  end
end

local t0 = vim.uv.hrtime()
local total_rounds, total_inc, total_full = 0, 0, 0
for _, name in ipairs({ "rust", "lua" }) do
  backend.force(name)
  math.randomseed(name == "rust" and 2024 or 4202)
  local bad = 0
  local st
  local function account()
    if st then
      check(st.stats.errors == 0, name .. ": incremental update raised errors: " .. st.stats.errors)
      total_inc, total_full = total_inc + st.stats.incremental, total_full + st.stats.full
    end
  end
  for round = 1, ROUNDS do
    if round == 1 or math.random() < 0.01 then
      account()
      api.nvim_buf_set_lines(A, 0, -1, false, rdoc())
      attach_both()
      st = md.state(A)
    end
    for _ = 1, (math.random() < 0.25) and math.random(2, 4) or 1 do
      random_edit(A)
    end
    local n = api.nvim_buf_line_count(A)
    -- view: often around the end of the last edit, sometimes anywhere
    local row = math.random(1, n)
    api.nvim_win_set_cursor(win_a, { row, 0 })
    if math.random() < 0.5 then vim.api.nvim_win_call(win_a, function() vim.cmd("normal! zz") end) end
    if not compare(("%s round %d"):format(name, round)) then
      bad = bad + 1
      if bad >= 5 then break end
    end
    -- scroll / move without edits now and then (renders rows outside the next view)
    if math.random() < 0.2 then
      api.nvim_win_set_cursor(win_a, { math.random(1, n), 0 })
      md._render_visible(A)
      api.nvim_exec_autocmds("CursorMoved", { buffer = A })
    end
    total_rounds = total_rounds + 1
  end
  account()
end
backend.force(nil)

for _, f in ipairs(failures) do print("FAIL " .. f) end
print(("incremental: %d random rounds (%.1f s; %d incremental / %d full updates), %d failures"):format(
  total_rounds, (vim.uv.hrtime() - t0) / 1e9, total_inc, total_full, #failures))
if #failures > 0 then os.exit(1) end

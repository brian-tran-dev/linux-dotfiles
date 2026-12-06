-- End-to-end render checks on tests/fixtures/sample.md with real treesitter conceal:
--   * table pipes line up (cell width measured by the treesitter oracle + our inline virt text)
--   * checkbox states, headings, bullets, callouts, code blocks get the expected marks
-- Runs once per backend (rust, lua).
local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local oracle = dofile(h.root .. "/tests/oracle.lua")
local backend = require("md_render.backend")
local md = require("md_render")
local api = vim.api
vim.o.columns, vim.o.lines = 160, 120

local failures = {}
local function check(cond, msg) if not cond then failures[#failures + 1] = msg end end

local function inline_width_in(buf, ns, row, a, b)
  local w = 0
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, { row, a }, { row, b }, { details = true })) do
    local d = m[4]
    if d.virt_text_pos == "inline" then
      for _, chunk in ipairs(d.virt_text) do w = w + vim.fn.strdisplaywidth(chunk[1]) end
    end
  end
  return w
end

local function run(name)
  backend.force(name)
  vim.cmd("enew!")
  vim.cmd("edit! " .. vim.fn.fnameescape(h.root .. "/tests/fixtures/sample.md"))
  local buf = api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"
  vim.treesitter.start(buf, "markdown")
  md.detach(buf)
  md.setup({ margin = 1000, anti_conceal = false })
  md.attach(buf)
  local st = md.state(buf)
  check(st ~= nil, name .. ": attached")
  local ns = require("md_render.render").ns
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local tablecore = require("md_render.tablecore")

  -- table spans from the scan: header (aux 1), delimiter (aux 2), body rows (aux 0)
  local K = require("md_render.scan").K
  local spans = {}
  for r = 0, #lines - 1 do
    if st.info[r * 4 + 1] == K.TABLE and st.info[r * 4 + 2] == 1 then
      local e = r + 1
      while st.info[(e + 1) * 4 + 1] == K.TABLE and st.info[(e + 1) * 4 + 2] == 0 do e = e + 1 end
      spans[#spans + 1] = { r, e }
    end
  end

  -- table alignment
  local ntables, nchecks = 0, 0
  for _, span in ipairs(spans) do
    do
      ntables = ntables + 1
      local cols = {} -- column index -> pipe display col
      for r = span[1], span[2] do
        local line = lines[r + 1]
        local cells = tablecore.split(line)
        local pos = 0
        local first = cells[1] and cells[1][1] or 1
        pos = vim.fn.strdisplaywidth(line:sub(1, first - 1))
        for ci, c in ipairs(cells) do
          local text = c[2] >= c[1] and line:sub(c[1], c[2]) or ""
          local w = (r == span[1] + 1) and vim.fn.strdisplaywidth(text) or oracle.width(text)
          w = w + inline_width_in(buf, ns, r, c[1] - 1, c[2])
          pos = pos + w
          if c[3] then
            if cols[ci] == nil then cols[ci] = pos
            elseif ci <= 3 then
              nchecks = nchecks + 1
              check(cols[ci] == pos, ("%s: table row %d col %d pipe at %d, expected %d (%q)"):format(name, r + 1, ci, pos, cols[ci], line))
            end
          end
          pos = pos + 1 -- the pipe
        end
      end
    end
  end

  check(ntables == 2, name .. ": expected 2 tables, got " .. ntables)
  check(nchecks >= 15, name .. ": expected >= 15 pipe checks, got " .. nchecks)

  -- marks by kind
  local function marks(row)
    return api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })
  end
  local function find_line(pat) for i, l in ipairs(lines) do if l:find(pat, 1, true) then return i - 1 end end end
  local function virt(row) local out = {} for _, m in ipairs(marks(row)) do for _, c in ipairs(m[4].virt_text or {}) do out[#out+1] = c[1] end end return table.concat(out, "|") end
  local expect_cb = { ["- [ ] unchecked"] = "󰄱", ["- [.] unchecked dot"] = "󰄱", ["- [x] checked"] = "󰱒", ["- [X] checked upper"] = "󰱒", ["- [o] checked o"] = "󰱒", ["- [-] due"] = "󰥔" }
  for text, icon in pairs(expect_cb) do
    local r = find_line(text)
    check(r and virt(r):find(icon, 1, true), name .. ": checkbox icon for " .. text)
    local concealed = false
    for _, m in ipairs(marks(r)) do if m[4].conceal == "" and m[3] == 0 and m[4].end_col == 5 then concealed = true end end
    check(concealed, name .. ": checkbox text concealed for " .. text)
  end
  check(virt(find_line("# Heading 1")):find("󰲡", 1, true), name .. ": h1 icon")
  check(virt(find_line("###### Heading 6")):find("󰲫", 1, true), name .. ": h6 icon")
  check(virt(find_line("- bullet one")):find("●", 1, true), name .. ": level-1 bullet")
  check(virt(find_line("  - nested bullet")):find("○", 1, true), name .. ": level-2 bullet")
  check(virt(find_line("> [!NOTE]")):find("Note", 1, true), name .. ": callout title")
  check(virt(find_line("```python")):find("python", 1, true), name .. ": code language label")
  local body = find_line("def f(x):")
  local has_bg = false
  for _, m in ipairs(marks(body)) do if m[4].line_hl_group == "MdRenderCode" then has_bg = true end end
  check(has_bg, name .. ": code body background")
  check(virt(find_line("## Heading 2 with")):find("󰌹", 1, true), name .. ": link icon in heading")
  local fm = find_line("title: Sample")
  check(#marks(fm) == 0, name .. ": front matter untouched")
  md.detach(buf)
end

run("rust")
run("lua")
backend.force(nil)

-- Characters md-render adds to tables: "-" on delimiter rows (MdRenderTableDelim), the pad
-- character in cells (MdRenderTablePad), placed against the cell text: `| a___ |`.
local function screen_rows(from, to, width)
  vim.cmd("redraw")
  local out = {}
  for r = from, to do
    local s = {}
    for c = 1, width do s[#s + 1] = vim.fn.screenstring(r, c) end
    out[#out + 1] = (table.concat(s):gsub("%s+$", ""))
  end
  return out
end

local function table_case(name, rows, expect, opts)
  vim.cmd("enew!")
  local buf = api.nvim_get_current_buf()
  api.nvim_buf_set_lines(buf, 0, -1, false, vim.list_extend(vim.deepcopy(rows), { "", "end" }))
  vim.bo[buf].filetype = "markdown"
  vim.treesitter.start(buf, "markdown")
  md.setup(vim.tbl_extend("force", { margin = 1000, anti_conceal = false }, opts or {}))
  md.attach(buf)
  api.nvim_win_set_cursor(0, { #rows + 2, 0 })
  vim.fn.winrestview({ topline = 1 })
  local got = screen_rows(1, #rows, 40)
  check(vim.deep_equal(got, expect), ("%s: screen\n%s\nexpected\n%s"):format(name, table.concat(got, "\n"), table.concat(expect, "\n")))
  local ns = require("md_render.render").ns
  local groups = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    if m[4].virt_text_pos == "inline" then
      for _, chunk in ipairs(m[4].virt_text) do groups[#groups + 1] = m[2] .. ":" .. chunk[1] .. ":" .. tostring(chunk[2]) end
    end
  end
  md.detach(buf)
  return table.concat(groups, " ")
end

for _, name in ipairs({ "rust", "lua" }) do
  backend.force(name)
  local marks = table_case(name .. " mockup", { "| Name | Size |", "|--|--|", "| a | 1234 |" },
    { "| Name | Size |", "|------|------|", "| a___ | 1234 |" })
  check(marks == "1:----:MdRenderTableDelim 1:----:MdRenderTableDelim 2:___:MdRenderTablePad",
    name .. ": table fill marks/groups: " .. marks)
  table_case(name .. " right/center", { "| Name | Mid | R |", "|---|:-:|--:|", "| a | b | c |", "| longer | x | 12345 |" },
    { "| Name__ | Mid | ____R |", "|--------|:---:|------:|", "| a_____ | _b_ | ____c |", "| longer | _x_ | 12345 |" })
  -- a blank cell is padded after its first space
  table_case(name .. " blank cell", { "| abc | bb |", "|---|---|", "|   | x |" },
    { "| abc | bb |", "|-----|----|", "| __  | x_ |" })
  -- widths are measured after conceal (and with link icons): " **bold** " is 6 cells
  table_case(name .. " concealed markup", { "| **bold** | x |", "|---|---|", "| [l](u) | y |" },
    { "| bold | x |", "|------|---|", "| 󰌹 l_ | y |" })
end
backend.force(nil)

-- pad_char option: any one-cell character, else "_"
local m1 = table_case("pad_char", { "| ab | c |", "|---|---|", "| a | c |" }, { "| ab | c |", "|----|---|", "| a· | c |" }, { table = { pad_char = "·" } })
check(m1:find("·:MdRenderTablePad", 1, true), "custom pad char used: " .. m1)
local m2 = table_case("pad_char fallback", { "| ab | c |", "|---|---|", "| a | c |" }, { "| ab | c |", "|----|---|", "| a_ | c |" }, { table = { pad_char = "ab" } })
check(m2:find("_:MdRenderTablePad", 1, true), "invalid pad char falls back to _: " .. m2)

-- highlight groups: fixed colour, default (overridable), re-applied on ColorScheme
local function fg(name) return api.nvim_get_hl(0, { name = name }).fg end
check(fg("MdRenderTablePad") == 0xcf9d1c and fg("MdRenderTableDelim") == 0xcf9d1c, "table fill colour #cf9d1c")
check(not api.nvim_get_hl(0, { name = "MdRenderTablePad" }).bold, "table pad not bold")
vim.cmd("highlight clear")
vim.cmd("doautocmd ColorScheme")
check(fg("MdRenderTablePad") == 0xcf9d1c and fg("MdRenderTableDelim") == 0xcf9d1c, "table colours re-applied on ColorScheme")
api.nvim_set_hl(0, "MdRenderTablePad", { fg = 0x112233 })
require("md_render.highlights").setup()
check(fg("MdRenderTablePad") == 0x112233, "user colour for MdRenderTablePad is kept (default = true)")

-- horizontal rule overlay: no wider than the window
vim.cmd("enew!")
do
  local buf = api.nvim_get_current_buf()
  api.nvim_buf_set_lines(buf, 0, -1, false, { "text", "", "---", "", "end" })
  vim.bo[buf].filetype = "markdown"
  md.setup({ margin = 1000, anti_conceal = false })
  md.attach(buf)
  local ns = require("md_render.render").ns
  local function hr_width()
    for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, { 2, 0 }, { 2, -1 }, { details = true })) do
      if m[4].virt_text then return vim.fn.strdisplaywidth(m[4].virt_text[1][1]) end
    end
  end
  check(hr_width() == api.nvim_win_get_width(0), "hr width = window width: " .. tostring(hr_width()))
  vim.cmd("vsplit")
  vim.cmd("vertical resize 50")
  vim.cmd("wincmd l")
  vim.cmd("vertical resize 40")
  md._resized(vim.fn.win_findbuf(buf)) -- WinResized does not fire under -l
  local widest = 0
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do widest = math.max(widest, api.nvim_win_get_width(w)) end
  check(hr_width() == widest, ("hr width = widest window (%s vs %d)"):format(tostring(hr_width()), widest))
  vim.cmd("only")
  md.detach(buf)
end
for _, f in ipairs(failures) do print("FAIL " .. f) end
print(("render: %d failures"):format(#failures))
if #failures > 0 then os.exit(1) end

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

  -- table alignment
  local seen, ntables, nchecks = {}, 0, 0
  for row, span in pairs(st.table_of) do
    if not seen[span] then
      seen[span] = true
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
for _, f in ipairs(failures) do print("FAIL " .. f) end
print(("render: %d failures"):format(#failures))
if #failures > 0 then os.exit(1) end

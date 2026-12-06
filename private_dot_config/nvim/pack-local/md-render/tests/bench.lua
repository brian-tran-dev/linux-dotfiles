-- Benchmark (headless): md-render's own cost for attach, edit re-layout, cursor moves and
-- page-downs, Rust vs Lua. Neovim's treesitter/conceal work is warmed up first and the
-- navigation commands are not timed, so only the renderer's time is reported.
-- Usage: nvim --clean --headless -l tests/bench.lua [file.md]
local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local file = _G.arg[1] or (h.root .. "/tests/fixtures/sample.md")
local backend = require("md_render.backend")
local md = require("md_render")
local api = vim.api
vim.o.columns, vim.o.lines = 160, 50
local hr = vim.uv.hrtime
local function ms(t) return (hr() - t) / 1e6 end

local function open()
  vim.cmd("edit! " .. vim.fn.fnameescape(file))
  local buf = api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"
  vim.treesitter.start(buf, "markdown")
  vim.wo.conceallevel = 2
  vim.treesitter.get_parser(buf):parse(true)
  return buf
end

-- Walk the buffer; only md-render's own calls are timed (navigation itself is not).
local function walk(buf, with_md)
  api.nvim_win_set_cursor(0, { 1, 0 })
  vim.fn.winrestview({ topline = 1 })
  local spent_moves, spent_pages = 0, 0
  local function step(keys)
    vim.cmd("normal! " .. keys)
    vim.fn.line("w$")
    if with_md then
      local t = hr()
      api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
      md._render_visible(buf)
      return ms(t)
    end
    return 0
  end
  for _ = 1, 200 do spent_moves = spent_moves + step("j") end
  for _ = 1, 30 do spent_pages = spent_pages + step("\6") end
  return spent_moves, spent_pages
end

-- setup() first, as at startup: its markdown query tuning must exist before treesitter starts
md.setup({})

local function bench(name)
  backend.force(name)
  local buf = open()
  md.attach(buf)
  md.detach(buf)
  walk(buf, false) -- warm up Neovim's own treesitter/conceal work
  local t = hr(); md.attach(buf); local attach = ms(t)
  t = hr(); for _ = 1, 20 do md._rescan(buf) end; local relayout = ms(t) / 20
  -- one-line edit in the middle: the debounced (incremental) update + render
  local n = api.nvim_buf_line_count(buf)
  local mid = math.floor(n / 2)
  api.nvim_win_set_cursor(0, { mid + 1, 0 })
  vim.cmd("normal! zz")
  local edit = 0
  collectgarbage("collect") -- don't bill the attach / full scans' garbage to the edits
  for i = 1, 20 do
    local line = api.nvim_buf_get_lines(buf, mid, mid + 1, false)[1]
    api.nvim_buf_set_lines(buf, mid, mid + 1, false, { line .. (i % 2 == 0 and "x" or "") })
    t = hr(); md._flush(buf); edit = edit + ms(t)
  end
  local m, p = walk(buf, true)
  print(("%-4s attach %.2f ms | full re-scan+render %.2f ms | edit update %.3f ms | 200 moves %.2f ms (%.3f ms/move) | 30 page-downs %.2f ms (%.2f ms/page)"):format(
    name, attach, relayout, edit / 20, m, m / 200, p, p / 30))
  md.detach(buf)
end
print(("file: %s (%d lines)"):format(file, #vim.fn.readfile(file)))
for _ = 1, 2 do bench("rust"); bench("lua") end

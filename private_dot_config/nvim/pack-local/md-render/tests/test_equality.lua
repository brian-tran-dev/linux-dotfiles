-- Rust core and Lua fallback must produce identical output (scan, tables, links, widths).
local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local backend = require("md_render.backend")
assert(vim.uv.fs_stat(backend.lib_path), "build the Rust core first (:MdRenderBuild)")

local function both(fn)
  backend.force("lua"); local a = fn()
  backend.force("rust"); local b = fn()
  backend.force(nil)
  return a, b
end

local fails = 0
local function same(label, input, a, b)
  if not vim.deep_equal(a, b) then
    fails = fails + 1
    if fails <= 10 then print(("DIFF %s for %q\n  lua=%s\n  rust=%s"):format(label, input, vim.inspect(a), vim.inspect(b))) end
  end
end

-- documents
local docs = {
  vim.fn.readfile(h.root .. "/tests/fixtures/sample.md"),
}
local scratch = "/tmp/claude-1000/-home-tpakhoa--config-nvim/7d22a78a-98a5-4196-93b3-0728184cf2d4/scratchpad/big.md"
if vim.uv.fs_stat(scratch) then docs[#docs + 1] = vim.fn.readfile(scratch) end
for _, f in ipairs(vim.fn.glob(vim.fn.expand("~/Project/youtube") .. "/*.md", false, true)) do docs[#docs + 1] = vim.fn.readfile(f) end
for _, lines in ipairs(docs) do
  local a, b = both(function() return backend.scan(lines) end)
  same("scan", lines[1], a, b)
  for _, l in ipairs(lines) do
    local x, y = both(function() return backend.links(l) end)
    same("links", l, x, y)
  end
end

-- random fuzz
math.randomseed(1234)
local pieces = { "*", "**", "_", "~~", "`", "[", "]", "(", ")", "![", "\\", "<", ">", "&lt;", "&nbsp;", " ", "a", "|", ":", "-",
  "#", "> ", "```", "- [ ] ", "- [x] ", "1. ", "中", "👍🏽", "\xff", "http://x", "\"t\"", "\t", "[!NOTE]", "---", "+++" }
local function rnd(maxp)
  local t = {}
  for _ = 1, math.random(0, maxp) do t[#t + 1] = pieces[math.random(#pieces)] end
  return table.concat(t)
end
for _ = 1, 3000 do
  local s = rnd(12)
  for _, mode in ipairs({ 0, 1, 2 }) do
    local a, b = both(function() return backend.width(s, mode) end)
    same("width" .. mode, s, a, b)
  end
  local a, b = both(function() return backend.links(s) end)
  same("links", s, a, b)
  local lines = {}
  for _ = 1, math.random(1, 8) do lines[#lines + 1] = rnd(8) end
  a, b = both(function() return backend.scan(lines) end)
  same("scan", table.concat(lines, "\\n"), a, b)
  local rows = { "|" .. rnd(5) .. "|" .. rnd(5) .. "|", "|---|:-:|", "| " .. rnd(6) .. " | " .. rnd(6) .. " |", rnd(6) }
  for _, mode in ipairs({ 0, 1, 2 }) do
    a, b = both(function() return backend.table(rows, mode, 2) end)
    same("table" .. mode, table.concat(rows, "\\n"), a, b)
  end
end
print(("equality: %d differences"):format(fails))
if fails > 0 then os.exit(1) end

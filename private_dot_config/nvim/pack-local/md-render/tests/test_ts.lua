-- Treesitter tuning (ts.lua):
--   * markdown highlights lose `conceal_lines` (keeping `conceal`), so fence lines stay
--     visible with md-render's label and typing does not pay Neovim's conceal_lines cost;
--   * code-block injections wait until their language is prepared in an idle moment.
-- Checked against $VIMRUNTIME's queries (what --clean loads) and, when present, the
-- nvim-treesitter queries installed in stdpath("data")/site (read only).
local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local md = require("md_render")
local ts = require("md_render.ts")
local api = vim.api
vim.o.columns, vim.o.lines = 80, 30

local failures = {}
local function check(c, m) if not c then failures[#failures + 1] = m end end

local function count(s, pat)
  return select(2, s:gsub(pat, ""))
end

-- 1. text transformations on every markdown query file we can find
local sources = {
  vim.env.VIMRUNTIME .. "/queries/markdown",
  vim.fn.expand("~/.local/share/nvim/site/queries/markdown"),
}
for _, dir in ipairs(sources) do
  local hl = vim.uv.fs_stat(dir .. "/highlights.scm") and table.concat(vim.fn.readfile(dir .. "/highlights.scm"), "\n")
  if hl then
    local out = ts.strip_conceal_lines(hl)
    check(out ~= nil, dir .. ": conceal_lines found")
    if out then
      check(not out:find("conceal_lines", 1, true), dir .. ": no conceal_lines left")
      check(count(out, '#set! conceal ""') == count(hl, '#set! conceal ""'), dir .. ": conceal kept")
      local ok, q = pcall(vim.treesitter.query.parse, "markdown", out)
      check(ok and not q.has_conceal_line, dir .. ": transformed highlights parse without conceal_lines")
    end
  end
  local inj = vim.uv.fs_stat(dir .. "/injections.scm") and table.concat(vim.fn.readfile(dir .. "/injections.scm"), "\n")
  if inj then
    local out = ts.add_ready_predicate(inj)
    check(out ~= nil and count(out, "#md%-render%-ready%? @injection%.language") == 1, dir .. ": predicate added once")
    check(out and pcall(vim.treesitter.query.parse, "markdown", out), dir .. ": transformed injections parse")
  end
end
-- edge cases: nothing to change, comments, strings, predicate arguments, top level
check(ts.strip_conceal_lines('((x) @a (#set! conceal ""))') == nil, "no conceal_lines: no override")
check(ts.add_ready_predicate("((x) @injection.content)") == nil, "no language capture: no override")
check(ts.strip_conceal_lines('; (#set! conceal_lines "")\n((x) @a (#set! conceal_lines ""))') == '; (#set! conceal_lines "")\n((x) @a )',
  "comment left alone, directive removed")
check(ts.strip_conceal_lines('((x) @a (#set! @a conceal_lines "") (#eq? @a "(#set! conceal_lines \\"\\")"))')
  == '((x) @a  (#eq? @a "(#set! conceal_lines \\"\\")"))', "capture form removed, string left alone")
check(ts.add_ready_predicate('((language) @injection.language (#eq? @injection.language "c"))')
  == '((language) @injection.language (#md-render-ready? @injection.language) (#eq? @injection.language "c"))',
  "predicate argument untouched")
check(ts.add_ready_predicate("(language) @injection.language") == nil, "top-level capture untouched")
check(ts.add_ready_predicate("((x) @a") == nil, "unbalanced text untouched")

-- 2. setup installs both overrides, idempotently, respecting `; extends` files
local extra = vim.fn.tempname()
vim.fn.mkdir(extra .. "/queries/markdown", "p")
vim.fn.writefile({ ";; extends", "((inline) @md_render_test)" }, extra .. "/queries/markdown/highlights.scm")
vim.opt.runtimepath:append(extra)
md.setup({})
local q = vim.treesitter.query.get("markdown", "highlights")
check(q and not q.has_conceal_line, "markdown highlights have no conceal_lines after setup")
check(q and vim.tbl_contains(q.captures, "md_render_test"), "extension file included")
check(q and vim.tbl_contains(q.captures, "markup.raw.block"), "base file included")
local qi = vim.treesitter.query.get("markdown", "injections")
local preds = 0
for _, pats in pairs(qi.info.patterns) do
  for _, p in ipairs(pats) do if p[1] == "md-render-ready?" then preds = preds + 1 end end
end
check(preds == 1, "injections carry the ready predicate once: " .. preds)
md.setup({})
check(vim.treesitter.query.get("markdown", "highlights") == q, "second setup keeps the same query (no re-set)")

-- 3. fence lines are shown, with md-render's label on the opening one
vim.cmd("enew")
local buf = api.nvim_get_current_buf()
api.nvim_buf_set_lines(buf, 0, -1, false, { "top", "```nosuchlang", "body", "```", "end" })
vim.bo[buf].filetype = "markdown"
vim.wait(200, function() return md.state(buf) ~= nil end, 5)
api.nvim_win_set_cursor(0, { 5, 0 })
vim.cmd("redraw")
local rows = {}
for r = 1, 5 do
  local s = {}
  for c = 1, 20 do s[#s + 1] = vim.fn.screenstring(r, c) end
  rows[r] = (table.concat(s):gsub("%s+$", ""))
end
check(vim.deep_equal(rows, { "top", "nosuchlang", "body", "", "end" }), "fence lines visible:\n" .. table.concat(rows, "\n"))

-- 4. injections wait for the language to be prepared (idle, one language per step)
local state = ts._state()
local function child(b, lang)
  local parser = vim.treesitter.get_parser(b)
  parser:parse(true)
  return parser:children()[lang] ~= nil
end
api.nvim_buf_set_lines(buf, 0, -1, false, { "# t", "", "```c", "int x;", "```", "", "```nosuchlang", "zz", "```", "", "text" })
check(vim.treesitter.highlighter.active[buf] ~= nil, "highlighter active")
check(not state.ready.c, "c not prepared yet")
check(not child(buf, "c"), "no c child before preparation")
check(child(buf, "markdown_inline"), "other injections unaffected")
check(vim.tbl_contains(state.queue, "c"), "c queued")
check(not vim.tbl_contains(state.queue, "nosuchlang"), "language without parser not queued")
-- typing (a key every 30 ms) holds preparation back
local t_end = vim.uv.hrtime() + 400e6
while vim.uv.hrtime() < t_end do
  api.nvim_feedkeys("lh", "nx", false)
  vim.wait(30)
end
check(not state.ready.c, "nothing prepared while keys keep coming")
vim.wait(2000, function() return state.ready.c end, 10)
check(state.ready.c, "c prepared after an idle moment")
check(child(buf, "c"), "c child after preparation")

-- a language whose injections name others literally: those are prepared first
api.nvim_buf_set_lines(buf, 0, -1, false, { "```lua", "vim.cmd('set nu')", "```" })
check(not child(buf, "lua"), "no lua child before preparation")
vim.wait(3000, function() return state.ready.lua end, 10)
check(state.ready.lua and state.ready.vim and state.ready.query, "lua ready after its literal injections (vim, query)")
check(child(buf, "lua"), "lua child after preparation")

-- buffers without an active highlighter keep Neovim's behaviour (injected at once)
local plain = api.nvim_create_buf(false, true)
api.nvim_buf_set_lines(plain, 0, -1, false, { "```vimdoc", "*tag*", "```" })
local parser = vim.treesitter.get_parser(plain, "markdown")
parser:parse(true)
check(parser:children().vimdoc ~= nil, "unhighlighted buffer: injected immediately")

vim.fn.delete(extra, "rf")
for _, f in ipairs(failures) do print("FAIL " .. f) end
print(("ts: %d failures"):format(#failures))
if #failures > 0 then os.exit(1) end

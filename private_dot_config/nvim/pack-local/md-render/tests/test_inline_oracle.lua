-- Concealed width from md_render.inline vs Neovim's real treesitter conceal (oracle).
-- Curated cases must all match; random fuzz reports a mismatch rate (informational).
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local I = require("md_render.inline")
local oracle = dofile(root .. "/tests/oracle.lua")
local curated = { " **bold** ", " *it* ", " `co|de` ", "`a", "b`", " [link](https://x.y) ", ' [l](u "title") ', " ![img](a.png) ",
 " [ref][lbl] ", " [col][] ", " [short] ", " [ ] ", " a\\|b ", " ~~st~~ ", " _u_ ", " __uu__ ", " a*b*c ", " a_b_c ", " ***x*** ",
 " **a *b* c** ", " &nbsp;x&lt; ", " &copy; ", " <https://a.b> ", " ``a`b`` ", " *a ", " ** ", " [a](b) [c](d) ", " [**b**](u) ",
 " foo*bar* ", " *foo*bar ", " [a]b ", " [a] (b) ", " 中文 ", " 😀 ", " x\\*y\\* ", "**中文**", "`中`", "[文](u)", " **a** `b` [c](d) ",
 "text with *emph* and **strong** and `code`", "[a](<u v>)", "[a]( u )", "~~a~~b", "a~~b~~c", "**a**b", "__a__b", "foo**bar**",
 "*(a)*", "[a](b)(c)", "\\[a]", "[a](u 'x')", "[a](u (t))", "![a](b \"c\")", "**[a](b)**", "*a [b](c) d*", "`[a](b)`",
 "<a@b.co>", "&amp;&lt;&gt;&quot;", "a | b", "x **y** z", "**", "****", "* a *", "_a_b", "a_b_", "__init__", "snake_case_name",
 "2*3*4", "**bold**text", "[x]", "[]", "![a]", "[a][]", "[a][b c]", "[a] [b]", "**a**b**c**" }
local fails = 0
for _, s in ipairs(curated) do
  local a, b = I.width(s, 2), oracle.width(s)
  if a ~= b then
    fails = fails + 1
    local _, vis = oracle.width(s)
    local h, r = I.analyze(s)
    print(("CURATED MISMATCH %q mine=%d oracle=%d oracle_vis=%q mine_vis=%q"):format(s, a, b, vis, I.visible(s, 2, h, r)))
  end
end
math.randomseed(7)
local alphabet = { "*", "**", "_", "__", "~~", "~", "`", "``", "[", "]", "(", ")", "![", "\\", "<", ">", "&lt;", " ", " ", "a", "b", "中", "x", "http://u", "\"t\"", "|", ":" }
local rmis, total = 0, 4000
local examples = {}
for _ = 1, total do
  local parts = {}
  for _ = 1, math.random(2, 10) do parts[#parts + 1] = alphabet[math.random(#alphabet)] end
  local s = table.concat(parts)
  local a, b = I.width(s, 2), oracle.width(s)
  if a ~= b then
    rmis = rmis + 1
    if #examples < 15 then local _, vis = oracle.width(s); local h, r = I.analyze(s); examples[#examples+1] = ("  %q mine=%q oracle=%q"):format(s, I.visible(s,2,h,r), vis) end
  end
end
print(("inline curated: %d/%d mismatches; fuzz: %d/%d (%.1f%%) mismatches"):format(fails, #curated, rmis, total, 100 * rmis / total))
for _, e in ipairs(examples) do print(e) end
if fails > 0 then os.exit(1) end

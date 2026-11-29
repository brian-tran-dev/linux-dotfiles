-- Lua width() must equal Neovim's strdisplaywidth() for every string tested.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local W = require("md_render.width")
local fails, n = 0, 0
local function check(s)
  n = n + 1
  local a, b = W.width(s), vim.fn.strdisplaywidth(s)
  if a ~= b then
    fails = fails + 1
    if fails <= 20 then print(("MISMATCH %q lua=%d nvim=%d"):format(s, a, b)) end
  end
end
local fixed = { "", "abc", "中文字", "👨‍👩‍👧", "🇻🇳🇻", "👍🏽x", "e\u{0301}", "☺\u{FE0F}", "❤\u{FE0F}x", "a\u{200D}b",
  "\u{1100}\u{1161}\u{11A8}", "가각", "क\u{093F}", "#\u{FE0F}\u{20E3}", "\u{0301}a", "ｱｲ", "Tiếng Việt có dấu", "🧑‍💻 code",
  "\xff\xfe", "\xe4\xb8", "abc\x80", "x\u{FEFF}y", "\u{0600}1" }
for _, s in ipairs(fixed) do check(s) end
-- random strings over interesting codepoint pools
math.randomseed(42)
local pools = { {0x20,0x7E}, {0x300,0x36F}, {0x4E00,0x4E50}, {0x1F300,0x1F64F}, {0x1F3FB,0x1F3FF}, {0x200D,0x200D}, {0xFE0F,0xFE0F},
  {0x1F1E6,0x1F1FF}, {0x1100,0x1112}, {0x1161,0x1175}, {0x11A8,0x11C2}, {0xAC00,0xAC40}, {0x0900,0x097F}, {0x2600,0x27BF},
  {0x0E00,0x0E7F}, {0xFF00,0xFF60}, {0x0600,0x0605}, {0xE000,0xE010} }
for _ = 1, 20000 do
  local parts = {}
  for _ = 1, math.random(1, 8) do
    local p = pools[math.random(#pools)]
    parts[#parts + 1] = vim.fn.nr2char(math.random(p[1], p[2]))
  end
  check(table.concat(parts))
end
print(("width: %d checked, %d mismatches"):format(n, fails))
if fails > 0 then os.exit(1) end

-- Run every headless test in this folder: nvim --clean --headless -l tests/run_all.lua
local dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local failed = 0
local tests = { "test_width", "test_inline_oracle", "test_equality", "test_render", "test_edit", "test_incremental",
  "test_lifecycle", "test_ts" }
for _, name in ipairs(tests) do
  local res = vim.system({ vim.v.progpath, "--clean", "--headless", "-l", dir .. "/" .. name .. ".lua" }, { text = true }):wait()
  local out = vim.trim((res.stdout or "") .. (res.stderr or ""))
  local summary = out:match("[^\n]*%d+[^\n]*mismatch[^\n]*") or out:match("[^\n]*: %d+ [^\n]*$") or out:sub(-200)
  print(("%s %-20s %s"):format(res.code == 0 and "PASS" or "FAIL", name, summary))
  if res.code ~= 0 then failed = failed + 1; print(out) end
end
if failed > 0 then os.exit(1) end

-- Runs :MdRenderBuild synchronously (used once to produce lib/).
local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local done, ok_res, msg_res
require("md_render.build").build(function(ok, msg) done, ok_res, msg_res = true, ok, msg end)
vim.wait(300000, function() return done end, 200)
print(ok_res, msg_res)
if not ok_res then os.exit(1) end

-- Shared setup for headless tests: put pack-local/core and md-render on rtp.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local core = vim.fn.fnamemodify(root, ":h") .. "/core"
vim.opt.runtimepath:append(core)
vim.opt.runtimepath:append(root)
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. core .. "/lua/?.lua;" .. package.path
return { root = root }

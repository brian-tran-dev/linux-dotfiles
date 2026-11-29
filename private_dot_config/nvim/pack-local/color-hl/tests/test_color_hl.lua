-- Run: nvim --clean --headless -l pack-local/color-hl/tests/test_color_hl.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)

local api = vim.api
local parse = require("color_hl.parse")
local opts = { names = true, RGB = true, RGBA = true, RRGGBB = true }

local failures = 0
local function eq(name, got, want)
	if not vim.deep_equal(got, want) then
		failures = failures + 1
		print(("FAIL %s\n  got:  %s\n  want: %s"):format(name, vim.inspect(got), vim.inspect(want)))
	else
		print("ok   " .. name)
	end
end

eq("rrggbb", parse.parse_line('bg = "#403B42"', opts), { { 6, 13, "403b42" } })
eq("rgb", parse.parse_line("color: #fff;", opts), { { 7, 11, "ffffff" } })
eq("rgba premultiplied", parse.parse_line("#f008", opts), { { 0, 5, "880000" } })
eq("8 digits not matched (RRGGBBAA off)", parse.parse_line("#ff00ff00", opts), {})
eq("5 digits not matched", parse.parse_line("#12345", opts), {})
eq("preceded by alnum", parse.parse_line("a#fff", opts), {})
eq("followed by alnum", parse.parse_line("#fffg", opts), {})
eq("two colors", parse.parse_line("#000 #ffffff", opts), { { 0, 4, "000000" }, { 5, 12, "ffffff" } })

eq("name lowercase", parse.parse_line("a red box", opts), { { 2, 5, "ff0000" } })
eq("name camelcase", parse.parse_line("LightBlue", opts), { { 0, 9, "add8e6" } })
eq("name uppercase ignored", parse.parse_line("RED", opts), {})
eq("name inside word ignored", parse.parse_line("reddish credit", opts), {})
eq("name after #", parse.parse_line("#red", opts), { { 1, 4, "ff0000" } })
eq("names disabled", parse.parse_line("red", vim.tbl_extend("force", opts, { names = false })), {})

eq("contrast white bg", parse.contrast_fg("ffffff"), "Black")
eq("contrast dark bg", parse.contrast_fg("403b42"), "White")
eq("contrast yellow", parse.contrast_fg("ffff00"), "Black")
eq("contrast blue", parse.contrast_fg("0000ff"), "White")

-- Decoration provider places ephemeral marks only for the visible rows.
local color_hl = require("color_hl")
color_hl.setup({})
local buf = api.nvim_get_current_buf()
local lines = {}
for i = 1, 200 do
	lines[i] = (i % 2 == 0) and ("x = '#00ff00' " .. i) or ("plain " .. i)
end
api.nvim_buf_set_lines(buf, 0, -1, false, lines)
vim.bo[buf].filetype = "lua"
eq("attached on FileType", color_hl.is_attached(buf), true)

local calls = {}
local real = api.nvim_buf_set_extmark
api.nvim_buf_set_extmark = function(b, n, row, col, o)
	if n == color_hl._ns then
		calls[#calls + 1] = { row = row, col = col, end_col = o.end_col, hl = o.hl_group, eph = o.ephemeral }
		return 1
	end
	return real(b, n, row, col, o)
end
local provider_on_win
do
	-- re-register to capture the callback table
	local real_set = api.nvim_set_decoration_provider
	api.nvim_set_decoration_provider = function(n, cb)
		provider_on_win = cb.on_win
		return real_set(n, cb)
	end
	color_hl.setup({})
	api.nvim_set_decoration_provider = real_set
end
provider_on_win("win", 1000, buf, 10, 19)
api.nvim_buf_set_extmark = real
eq("marks for 5 visible color rows", #calls, 5)
eq("mark details", calls[1], { row = 11, col = 5, end_col = 12, hl = "ColorHl_00ff00", eph = true })
local hl = api.nvim_get_hl(0, { name = "ColorHl_00ff00" })
eq("hl group colors", { hl.bg, hl.fg }, { 0x00ff00, 0x000000 })

-- Toggle disables the provider.
color_hl.enabled = false
calls = {}
provider_on_win("win", 1000, buf, 0, 50)
eq("disabled -> no marks", #calls, 0)

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all color-hl tests passed")

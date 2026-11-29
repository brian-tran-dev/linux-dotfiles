-- Run: nvim --clean --headless -l pack-local/pretty-hover/tests/test_parser.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(vim.fn.fnamemodify(root, ":h") .. "/core")

local config = require("pretty_hover.config")
local parser = require("pretty_hover.parser")
local cfg = config.set({})

local failures = 0
local function eq(name, got, want)
	if not vim.deep_equal(got, want) then
		failures = failures + 1
		print(("FAIL %s\n  got:  %s\n  want: %s"):format(name, vim.inspect(got), vim.inspect(want)))
	else
		print("ok   " .. name)
	end
end

-- empty / nil input (upstream fixes)
eq("nil input", parser.convert(nil, cfg).lines, {})
eq("empty string", parser.convert("", cfg).lines, {})
eq("empty table", parser.convert({}, cfg).lines, {})

-- brief + params + return
local doxy = table.concat({
	"@brief Adds two numbers.",
	"Longer description.",
	"@param a first value",
	"@param[in] b second value",
	"@tparam T value type",
	"@return the sum",
	"",
}, "\n")
eq("doxygen brief/params/return", parser.convert(doxy, cfg).lines, {
	"**Adds two numbers.**",
	"",
	"Longer description.",
	"---",
	"**Parameters**",
	"`a` first value",
	"`b` second value",
	"---",
	"**Types**",
	"`T` value type",
	"",
	"**Return** the sum",
})

-- brief on its own line bolds the next line
eq("brief start", parser.convert({ "@brief", "Next line text" }, cfg).lines, { "", "**Next line text**" })

-- class header + listing
eq("class header", parser.convert({ "@class Foo", "@li one" }, cfg).lines, { "### Foo", "", "- one" })

-- references
eq("references", parser.convert({ "See @ref other_fn, and @c value." }, cfg).lines, {
	"See **other_fn**, and **value**.",
})

-- code block with language and untouched indentation
eq("code block", parser.convert({ "Example:", "@code{.lua}", "  local x  =  1", "@endcode" }, cfg).lines, {
	"Example:",
	"```lua",
	"  local x  =  1",
	"```",
})

-- highlighted keyword lines
local out = parser.convert({ "intro", "@note be careful", "@warning danger" }, cfg)
eq("hl lines text", out.lines, { "intro", "NOTE be careful", "WARNING danger" })
table.sort(out.hl, function(a, b)
	return a.line < b.line
end)
eq("hl lines data", out.hl, {
	{ line = 1, col_end = 4, group = "info" },
	{ line = 2, col_end = 7, group = "warning" },
})

-- JSDoc as rendered by ts_ls
eq("jsdoc params", parser.convert({ "Sum.", "", "*@param* `a` — first", "*@returns* — total" }, cfg).lines, {
	"Sum.",
	"",
	"---",
	"**Parameters**",
	"`a` — first",
	"",
	"**Return** — total",
})

-- lua_ls style
eq("lua_ls params", parser.convert({ "Adds.", "", "@*param* `a` — first", "", "@*return* `sum`" }, cfg).lines, {
	"Adds.",
	"",
	"---",
	"**Parameters**",
	"`a` — first",
	"",
	"",
	"**Return** `sum`",
})

-- upstream fixes: &nbsp;, <hr>, \`
eq("nbsp/hr/backtick", parser.convert({ "a&nbsp;b", "<hr>", "\\`x\\`" }, cfg).lines, { "a b", "---", "`x`" })

-- html link
eq("html link", parser.convert({ 'see \\<a href="https://x.y">docs\\</a>' }, cfg).lines, { "see [docs](https://x.y)" })

-- ```text fences dropped
eq("text fence", parser.convert({ "```text", "plain", "```" }, cfg).lines, { "", "plain", "" })

-- one-liner code block collapses
local one = parser.convert({ "```lua", "function f()", "```" }, cfg)
eq("one liner", { one.lines, one.one_liner }, { { "function f()" }, true })

-- number formats
local number = require("pretty_hover.number")
eq("number hex", number.parse("0xFF"), 255)
eq("number bin", number.parse("0b1010"), 10)
eq("number oct", number.parse("0o17"), 15)
eq("number dec suffix", number.parse("1_000ul"), 1000)
eq("number reject", number.parse("abc"), nil)
eq("number reps", number.representations(1234567), {
	"### Number types:",
	"---",
	"Binary: 0b1 0010 1101 0110 1000 0111",
	"Octal: 0o455 3207",
	"Decimal: 1 234 567",
	"Hexadecimal: 0x12 D687",
})

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all parser tests passed")

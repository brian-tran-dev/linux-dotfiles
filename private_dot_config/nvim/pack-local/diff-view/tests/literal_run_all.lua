-- Run every diff-view test file, each in its own headless Neovim:
--   nvim --clean --headless -l pack-local/diff-view/tests/run_all.lua
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local files = vim.fn.glob(here .. "/test_*.lua", false, true)
table.sort(files)
local failed = {}
for _, f in ipairs(files) do
	local res = vim.system({ vim.v.progpath, "--clean", "--headless", "-l", f }, { text = true }):wait(600000)
	local out = (res.stdout or "") .. (res.stderr or "")
	local summary = out:match("([%w_%-]+: %d+ passed, %d+ failed)%s*$") or ("exit " .. tostring(res.code))
	print(("%s %-22s %s"):format(res.code == 0 and "ok  " or "FAIL", vim.fs.basename(f), summary))
	if res.code ~= 0 then
		failed[#failed + 1] = f
		for line in out:gmatch("[^\n]+") do
			if line:match("^FAIL") or line:match("^%s+") then
				print("     " .. line)
			end
		end
	end
end
print(("diff-view: %d files, %d failed"):format(#files, #failed))
os.exit(#failed == 0 and 0 or 1)

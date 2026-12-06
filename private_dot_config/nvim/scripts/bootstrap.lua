-- Run by scripts/bootstrap.sh *after* init.lua has loaded, so vim.pack has
-- already installed every plugin at its lockfile revision.
--   nvim --headless --cmd "let g:pack_confirm = v:false" -c "luafile scripts/bootstrap.lua"
-- Installs treesitter parsers, Mason tools, blink.cmp's fuzzy binary and builds
-- md-render's and diff-view's Rust cores, then exits with 0 (all ok) or 1 (something failed).
local results = {}
local function report(ok, name, detail)
	results[#results + 1] = { ok = ok, name = name, detail = detail or "" }
	-- Leading newline: plugin progress messages do not end with one.
	io.stdout:write(("\n  %s %-22s %s\n"):format(ok and "[ ok ]" or "[FAIL]", name, detail or ""))
	io.stdout:flush()
end

local function step(name, fn)
	local ok, err = pcall(fn)
	if not ok then
		report(false, name, tostring(err))
	end
end

-- 1. Plugins: init.lua already ran vim.pack.add for everything.
step("plugins", function()
	local plugins = vim.pack.get(nil, { info = false })
	local inactive = {}
	for _, p in ipairs(plugins) do
		if not p.active then
			inactive[#inactive + 1] = p.spec.name
		end
	end
	report(#plugins > 0, "plugins", ("%d installed%s"):format(
		#plugins,
		#inactive > 0 and (", not loaded: " .. table.concat(inactive, ", ")) or ""
	))
end)

-- 2. Treesitter: recompile/refresh all installed parsers for this nvim-treesitter revision.
step("treesitter parsers", function()
	local ts = require("nvim-treesitter")
	local ok = ts.update():wait(600000)
	report(ok ~= false, "treesitter parsers", ("%d installed"):format(#ts.get_installed()))
end)

-- 3. Mason: every server/formatter in lua/plugins/lsp.lua (blocking).
step("mason tools", function()
	vim.cmd("MasonToolsInstallSync")
	local registry = require("mason-registry")
	local missing = {}
	local mappings = require("mason-lspconfig").get_mappings().lspconfig_to_package
	for _, name in ipairs(require("config.mason_tools")) do
		local pkg = mappings[name] or name
		if type(pkg) == "string" and not registry.is_installed(pkg) then
			missing[#missing + 1] = pkg
		end
	end
	report(#missing == 0, "mason tools", #missing == 0 and "all installed" or ("missing: " .. table.concat(missing, ", ")))
end)

-- 4. blink.cmp prebuilt fuzzy matcher (downloaded from the blink.cmp GitHub release for the pinned tag).
step("blink.cmp fuzzy", function()
	local done, err, impl
	require("blink.cmp.fuzzy.download").ensure_downloaded(function(e, i)
		done, err, impl = true, e, i
	end)
	vim.wait(180000, function()
		return done
	end, 200)
	report(done and not err, "blink.cmp fuzzy", not done and "timed out" or (err or ("implementation: " .. tostring(impl or "rust"))))
end)

-- 5. md-render Rust core (temp build dir, only the .so is kept in pack-local/md-render/lib/).
step("md-render rust", function()
	local done, ok, msg
	require("md_render.build").build(function(o, m)
		done, ok, msg = true, o, m
	end)
	vim.wait(600000, function()
		return done
	end, 200)
	report(done and ok, "md-render rust", (msg or "timed out"):gsub("\n.*", ""))
end)

-- 6. diff-view Rust core (same rules: temp build dir, only the .so is kept in pack-local/diff-view/lib/).
step("diff-view rust", function()
	local done, ok, msg
	require("diff_view.build").build(function(o, m)
		done, ok, msg = true, o, m
	end)
	vim.wait(600000, function()
		return done
	end, 200)
	report(done and ok, "diff-view rust", (msg or "timed out"):gsub("\n.*", ""))
end)

local failed = 0
for _, r in ipairs(results) do
	if not r.ok then
		failed = failed + 1
	end
end
vim.cmd(failed == 0 and "qa!" or "cquit! 1")

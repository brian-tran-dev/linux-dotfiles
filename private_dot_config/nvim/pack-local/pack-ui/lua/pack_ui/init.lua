-- pack-ui: a dashboard for the built-in vim.pack plugin manager.
local api = vim.api
local check = require("pack_ui.check")
local sanitize = require("pack_local.util").sanitize

local M = {}

local ns = api.nvim_create_namespace("pack_ui")

---@class PackUiConfig
local defaults = {
	width = 0.8, -- fraction of the editor
	height = 0.75,
	config_dir = vim.fn.stdpath("config"), -- where lua/plugins and pack-local live
}

---@type PackUiConfig
M.config = vim.deepcopy(defaults)

---@class PackUiItem
---@field name string
---@field kind "pack"|"local"
---@field plug? table vim.pack.get() entry
---@field path string

local ui = {
	buf = nil, ---@type integer?
	win = nil, ---@type integer?
	items = {}, ---@type table<integer, PackUiItem> line (1-based) -> item
	checking = false,
	progress = nil, ---@type { [1]: integer, [2]: integer }? plugins checked / total while checking
}

local HELP = {
	{ "u", "update" },
	{ "U", "update all" },
	{ "c", "check" },
	{ "L", "restore lockfile" },
	{ "d", "delete" },
	{ "X", "clean" },
	{ "o", "open repo" },
	{ "l", "log" },
	{ "<CR>", "loader" },
	{ "R", "refresh" },
	{ "q", "close" },
}

local function set_highlights()
	local links = {
		PackUiTitle = "Title",
		PackUiKey = "Special",
		PackUiDim = "Comment",
		PackUiActive = "DiagnosticOk",
		PackUiInactive = "Comment",
		PackUiLocal = "Function",
		PackUiUpdate = "DiagnosticWarn",
		PackUiError = "DiagnosticError",
		PackUiName = "Normal",
		PackUiSection = "Title",
	}
	for group, target in pairs(links) do
		api.nvim_set_hl(0, group, { link = target, default = true })
	end
end

local function relative(t)
	local d = os.time() - t
	if d < 60 then
		return "just now"
	elseif d < 3600 then
		return ("%d min ago"):format(math.floor(d / 60))
	elseif d < 86400 then
		return ("%d h ago"):format(math.floor(d / 3600))
	end
	return ("%d days ago"):format(math.floor(d / 86400))
end

---@param s string
---@param n integer max characters
local function clip(s, n)
	if vim.fn.strchars(s) <= n then
		return s
	end
	return vim.fn.strcharpart(s, 0, n - 1) .. "…"
end

--- Status text + highlight of a vim.pack plugin row.
---@param p table vim.pack.get() entry
---@param info? PackUiCheckEntry last check result for it
local function plugin_status(p, info)
	local status, hl = "", "PackUiDim"
	if not p.active then
		status, hl = "inactive", "PackUiInactive"
	end
	if not info then
		return status, hl
	end
	if info.rev ~= p.rev then
		-- Computed for another revision (updated or restored since): its count is stale.
		if info.target and p.rev == info.target then
			return p.active and "up to date" or status, hl
		end
		return "needs re-check", "PackUiDim"
	end
	if info.error then
		return "check failed: " .. clip(sanitize(tostring(info.error)), 60), "PackUiError"
	elseif info.behind and info.behind > 0 then
		return ("↑ %d new commit%s"):format(info.behind, info.behind == 1 and "" or "s"), "PackUiUpdate"
	elseif info.behind == 0 and p.active then
		return "up to date", "PackUiDim"
	end
	return status, hl
end

local function version_label(plug)
	local v = plug.spec.version
	if v == nil then
		return "default branch"
	end
	return tostring(v)
end

--- Plugins under pack-local/ (each directory except rules/).
---@return PackUiItem[]
local function local_plugins()
	local dir = vim.fs.joinpath(M.config.config_dir, "pack-local")
	local out = {}
	if not vim.uv.fs_stat(dir) then
		return out
	end
	for name, kind in vim.fs.dir(dir) do
		if kind == "directory" and name ~= "rules" then
			out[#out + 1] = { name = name, kind = "local", path = vim.fs.joinpath(dir, name) }
		end
	end
	table.sort(out, function(a, b)
		return a.name < b.name
	end)
	return out
end

---@return PackUiItem[]
local function pack_plugins()
	local ok, plugs = pcall(vim.pack.get, nil, { info = false })
	if not ok then
		return {}
	end
	local out = {}
	for _, p in ipairs(plugs) do
		out[#out + 1] = { name = p.spec.name, kind = "pack", plug = p, path = p.path }
	end
	table.sort(out, function(a, b)
		return a.name:lower() < b.name:lower()
	end)
	return out
end

--- Build lines + highlight spans. Exposed for tests.
---@return string[] lines, table[] highlights, table<integer, PackUiItem> items
function M.build()
	local packs, locals = pack_plugins(), local_plugins()
	local last = check.load()
	local active = 0
	for _, it in ipairs(packs) do
		if it.plug.active then
			active = active + 1
		end
	end

	local lines, hls, items = {}, {}, {}
	local function add(line, spans, item)
		lines[#lines + 1] = line
		for _, s in ipairs(spans or {}) do
			hls[#hls + 1] = { #lines - 1, s[1], s[2], s[3] }
		end
		if item then
			items[#lines] = item
		end
	end

	local title = " vim.pack"
	local stats = ("  %d managed · %d active · %d local"):format(#packs, active, #locals)
	local checked, failed = "", ""
	if ui.checking then
		local progress = ui.progress and (" %d/%d"):format(ui.progress[1], ui.progress[2]) or ""
		checked = "   checking for updates…" .. progress
	elseif last then
		checked = "   last check: " .. relative(last.time)
		local n = 0
		for _, it in ipairs(packs) do
			local info = last.plugins[it.name]
			if info and info.error and info.rev == it.plug.rev then
				n = n + 1
			end
		end
		failed = n > 0 and ("  · %d failed"):format(n) or ""
	else
		checked = "   never checked"
	end
	local c1 = #title + #stats
	local c2 = c1 + #checked
	add(title .. stats .. checked .. failed, {
		{ 0, #title, "PackUiTitle" },
		{ #title, c1, "PackUiDim" },
		{ c1, c2, ui.checking and "PackUiUpdate" or "PackUiDim" },
		{ c2, c2 + #failed, "PackUiError" },
	})

	local help, spans = " ", {}
	for _, h in ipairs(HELP) do
		local start = #help
		help = help .. h[1]
		spans[#spans + 1] = { start, #help, "PackUiKey" }
		local s2 = #help
		help = help .. " " .. h[2] .. "  "
		spans[#spans + 1] = { s2, #help, "PackUiDim" }
	end
	add(help, spans)
	add("")

	local namew = 10
	for _, it in ipairs(packs) do
		namew = math.max(namew, vim.fn.strdisplaywidth(it.name))
	end
	for _, it in ipairs(locals) do
		namew = math.max(namew, vim.fn.strdisplaywidth(it.name))
	end

	add(" Plugins", { { 0, 8, "PackUiSection" } })
	for _, it in ipairs(packs) do
		local p = it.plug
		local icon = p.active and "●" or "○"
		local name = it.name .. string.rep(" ", namew - vim.fn.strdisplaywidth(it.name))
		local ver = version_label(p)
		ver = ver .. string.rep(" ", math.max(1, 18 - #ver))
		local rev = (p.rev or ""):sub(1, 7)
		local status, status_hl = plugin_status(p, last and last.plugins[it.name])
		local line = (" %s %s  %s %s  %s"):format(icon, name, ver, rev, status)
		local c1 = 1 + #icon
		local c2 = c1 + 1 + #name
		local c3 = c2 + 2 + #ver
		local c4 = c3 + 1 + #rev
		add(line, {
			{ 1, c1, p.active and "PackUiActive" or "PackUiInactive" },
			{ c1 + 1, c2, p.active and "PackUiName" or "PackUiInactive" },
			{ c2 + 2, c3, "PackUiDim" },
			{ c3 + 1, c4, "PackUiKey" },
			{ c4 + 2, #line, status_hl },
		}, it)
	end

	if #locals > 0 then
		add("")
		add(" Local (pack-local/)", { { 0, 20, "PackUiSection" } })
		for _, it in ipairs(locals) do
			local icon = "◆"
			local name = it.name .. string.rep(" ", namew - vim.fn.strdisplaywidth(it.name))
			local line = (" %s %s  local"):format(icon, name)
			local c1 = 1 + #icon
			add(line, {
				{ 1, c1, "PackUiLocal" },
				{ c1 + 1, c1 + 1 + #name, "PackUiName" },
				{ c1 + 3 + #name, #line, "PackUiDim" },
			}, it)
		end
	end
	return lines, hls, items
end

local function render()
	if not (ui.buf and api.nvim_buf_is_valid(ui.buf)) then
		return
	end
	local lines, hls, items = M.build()
	ui.items = items
	vim.bo[ui.buf].modifiable = true
	api.nvim_buf_set_lines(ui.buf, 0, -1, false, lines)
	vim.bo[ui.buf].modifiable = false
	api.nvim_buf_clear_namespace(ui.buf, ns, 0, -1)
	for _, h in ipairs(hls) do
		pcall(api.nvim_buf_set_extmark, ui.buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4] })
	end
end

function M.close()
	if ui.win and api.nvim_win_is_valid(ui.win) then
		api.nvim_win_close(ui.win, true)
	end
	ui.win = nil
end

local function current_item()
	if not (ui.win and api.nvim_win_is_valid(ui.win)) then
		return nil
	end
	return ui.items[api.nvim_win_get_cursor(ui.win)[1]]
end

local function require_pack(item, what)
	if not item then
		vim.notify("pack-ui: move the cursor to a plugin first", vim.log.levels.WARN)
		return false
	end
	if item.kind ~= "pack" then
		vim.notify(("pack-ui: %s is a local plugin (edit it in pack-local/); cannot %s"):format(item.name, what),
			vim.log.levels.WARN)
		return false
	end
	return true
end

--- Find the loader file + line mentioning a plugin.
---@param item PackUiItem
---@return string|nil file, integer|nil line
function M.find_loader(item)
	local dir = vim.fs.joinpath(M.config.config_dir, "lua", "plugins")
	if not vim.uv.fs_stat(dir) then
		return nil
	end
	local needles = {}
	if item.kind == "local" then
		needles = { ('add_local("%s")'):format(item.name), ("add_local('%s')"):format(item.name) }
	else
		local src = item.plug.spec.src or ""
		local repo = src:gsub("%.git$", ""):match("github%.com/(.+)$")
		if repo then
			needles[#needles + 1] = '"' .. repo .. '"'
			needles[#needles + 1] = "'" .. repo .. "'"
		end
		needles[#needles + 1] = src
		needles[#needles + 1] = item.name
	end
	local files = {}
	for name, kind in vim.fs.dir(dir) do
		if kind == "file" and name:sub(-4) == ".lua" then
			files[#files + 1] = vim.fs.joinpath(dir, name)
		end
	end
	table.sort(files)
	for _, needle in ipairs(needles) do
		for _, file in ipairs(files) do
			for lnum, line in ipairs(vim.fn.readfile(file)) do
				if line:find(needle, 1, true) then
					return file, lnum
				end
			end
		end
	end
end

local actions = {}

function actions.update()
	local item = current_item()
	if require_pack(item, "update") then
		M.close()
		vim.pack.update({ item.name })
	end
end

function actions.update_all()
	M.close()
	vim.pack.update()
end

function actions.check()
	if ui.checking then
		return
	end
	local plugs = {}
	for _, it in pairs(ui.items) do
		if it.kind == "pack" then
			plugs[#plugs + 1] = it.plug
		end
	end
	ui.checking, ui.progress = true, { 0, #plugs }
	render()
	local function finished()
		ui.checking, ui.progress = false, nil
		render()
	end
	-- check.run always calls back (failures and timeouts become per-plugin errors); if it
	-- cannot even start, don't leave the panel stuck in "checking".
	local ok, err = pcall(check.run, plugs, finished, function(n, total)
		ui.progress = { n, total }
		render()
	end)
	if not ok then
		finished()
		vim.notify("pack-ui: update check failed: " .. tostring(err), vim.log.levels.ERROR)
	end
end

function actions.restore()
	M.close()
	vim.pack.update(nil, { target = "lockfile" })
end

function actions.delete()
	local item = current_item()
	if not require_pack(item, "delete") then
		return
	end
	if item.plug.active then
		vim.notify(("pack-ui: %s is active; remove it from lua/plugins first, restart, then delete"):format(item.name),
			vim.log.levels.WARN)
		return
	end
	if vim.fn.confirm(("Delete %s from disk?"):format(item.name), "&Yes\n&No", 2) == 1 then
		vim.pack.del({ item.name })
		render()
	end
end

function actions.clean()
	local names = {}
	for _, it in pairs(ui.items) do
		if it.kind == "pack" and not it.plug.active then
			names[#names + 1] = it.name
		end
	end
	if #names == 0 then
		vim.notify("pack-ui: no inactive plugins to clean")
		return
	end
	table.sort(names)
	if vim.fn.confirm("Delete inactive plugins?\n" .. table.concat(names, "\n"), "&Yes\n&No", 2) == 1 then
		vim.pack.del(names)
		render()
	end
end

function actions.open_repo()
	local item = current_item()
	if not require_pack(item, "open its repository") then
		return
	end
	local src = item.plug.spec.src or ""
	local url = src:gsub("%.git$", "")
	if not url:match("^https?://") then
		vim.notify("pack-ui: not a web URL: " .. src, vim.log.levels.WARN)
		return
	end
	vim.ui.open(url)
end

function actions.log()
	local path = vim.fs.joinpath(vim.fn.stdpath("log"), "nvim-pack.log")
	if not vim.uv.fs_stat(path) then
		vim.notify("pack-ui: no nvim-pack.log yet")
		return
	end
	M.close()
	vim.cmd("tab sview " .. vim.fn.fnameescape(path))
	vim.bo.modifiable = false
	vim.cmd("normal! G")
end

function actions.loader()
	local item = current_item()
	if not item then
		return
	end
	local file, lnum = M.find_loader(item)
	if not file then
		vim.notify("pack-ui: no loader in lua/plugins mentions " .. item.name, vim.log.levels.WARN)
		return
	end
	M.close()
	vim.cmd("edit " .. vim.fn.fnameescape(file))
	api.nvim_win_set_cursor(0, { lnum, 0 })
end

function actions.refresh()
	render()
end

M.actions = actions

local KEYMAPS = {
	{ "u", actions.update, "Update plugin" },
	{ "U", actions.update_all, "Update all plugins" },
	{ "c", actions.check, "Check for updates (fetch)" },
	{ "L", actions.restore, "Restore lockfile revisions" },
	{ "d", actions.delete, "Delete inactive plugin" },
	{ "X", actions.clean, "Delete all inactive plugins" },
	{ "o", actions.open_repo, "Open repository URL" },
	{ "l", actions.log, "View nvim-pack.log" },
	{ "<CR>", actions.loader, "Jump to loader file" },
	{ "R", actions.refresh, "Refresh" },
	{ "q", M.close, "Close" },
	{ "<Esc>", M.close, "Close" },
	{ "<C-c>", M.close, "Close" },
}

function M.open()
	if ui.win and api.nvim_win_is_valid(ui.win) then
		api.nvim_set_current_win(ui.win)
		render()
		return
	end
	ui.buf = api.nvim_create_buf(false, true)
	vim.bo[ui.buf].bufhidden = "wipe"
	vim.bo[ui.buf].filetype = "packui"
	local cols, rows = vim.o.columns, vim.o.lines
	local width = math.max(60, math.floor(cols * M.config.width))
	local height = math.max(10, math.floor(rows * M.config.height))
	width, height = math.min(width, cols - 2), math.min(height, rows - 4)
	ui.win = api.nvim_open_win(ui.buf, true, {
		relative = "editor",
		width = width,
		height = height,
		row = math.floor((rows - height) / 2) - 1,
		col = math.floor((cols - width) / 2),
		style = "minimal",
		border = "rounded",
		title = " Plugins ",
		title_pos = "center",
	})
	vim.wo[ui.win].cursorline = true
	vim.wo[ui.win].wrap = false
	vim.wo[ui.win].winhighlight = "Normal:NormalFloat,FloatBorder:FloatBorder"
	for _, km in ipairs(KEYMAPS) do
		vim.keymap.set("n", km[1], km[2], { buffer = ui.buf, nowait = true, silent = true, desc = km[3] })
	end
	render()
	-- Start on the first plugin row.
	for lnum = 1, api.nvim_buf_line_count(ui.buf) do
		if ui.items[lnum] then
			api.nvim_win_set_cursor(ui.win, { lnum, 1 })
			break
		end
	end
end

---@param opts? PackUiConfig
function M.setup(opts)
	M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	set_highlights()
	-- Also defined in plugin/; repeated here so it exists however the plugin was loaded.
	api.nvim_create_user_command("PackUI", M.open, { desc = "Open the vim.pack plugin dashboard", force = true })
	api.nvim_create_autocmd("ColorScheme", {
		group = api.nvim_create_augroup("pack_ui", { clear = true }),
		callback = set_highlights,
	})
end

--- For tests.
function M._state()
	return ui
end

return M

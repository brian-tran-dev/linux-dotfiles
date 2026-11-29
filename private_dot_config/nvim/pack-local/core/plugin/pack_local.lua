vim.api.nvim_create_user_command("PackLocalCacheClear", function(opts)
	local plugin = opts.args ~= "" and opts.args or nil
	require("pack_local.cache").clear(plugin)
	vim.notify("pack-local cache cleared" .. (plugin and (": " .. plugin) or ""))
end, {
	nargs = "?",
	desc = "Clear pack-local plugin caches (all, or one plugin)",
	complete = function()
		local root = vim.fs.joinpath(vim.fn.stdpath("cache"), "pack-local")
		local out = {}
		if vim.uv.fs_stat(root) then
			for name, kind in vim.fs.dir(root) do
				if kind == "directory" then
					out[#out + 1] = name
				end
			end
		end
		return out
	end,
})

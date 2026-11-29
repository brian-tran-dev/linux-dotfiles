-- Formatting with conform.nvim. Formatter binaries are installed by
-- mason-tool-installer (see lsp.lua); biome comes from each project's node_modules.
require("config.pack").add({ "stevearc/conform.nvim" })

local oxfmt_configs = { ".oxfmtrc.json", ".oxfmtrc.jsonc" }
local eslint_configs = {
	"eslint.config.js",
	"eslint.config.mjs",
	"eslint.config.cjs",
	"eslint.config.ts",
	"eslint.config.mts",
	"eslint.config.cts",
	".eslintrc",
	".eslintrc.js",
	".eslintrc.cjs",
	".eslintrc.json",
	".eslintrc.yml",
	".eslintrc.yaml",
}

-- First available wins: oxfmt (if configured), eslint_d (if configured), prettier.
local js_formatters = { "oxfmt", "eslint_d", "prettier", stop_after_first = true }

local conform = require("conform")
local util = require("conform.util")

conform.setup({
	formatters_by_ft = {
		lua = { "stylua" },
		javascript = js_formatters,
		javascriptreact = js_formatters,
		typescript = js_formatters,
		typescriptreact = js_formatters,
		html = { "prettier" },
		css = { "prettier" },
		scss = { "prettier" },
		json = { "prettier" },
		jsonc = { "biome-format" },
		yaml = { "prettier" },
		markdown = { "prettier" },
		toml = { "taplo" },
		typst = { "typstyle" },
	},
	format_on_save = function() end,
	formatters = {
		oxfmt = {
			condition = function(_, ctx)
				return vim.fs.root(ctx.dirname, oxfmt_configs) ~= nil
			end,
		},
		eslint_d = {
			condition = function(_, ctx)
				return vim.fs.root(ctx.dirname, eslint_configs) ~= nil
			end,
		},
		["biome-format"] = {
			command = util.from_node_modules("biome"),
			stdin = true,
			args = {
				"check",
				"--write",
				"--formatter-enabled=true",
				"--linter-enabled=false",
				"--assist-enabled=true",
				"--stdin-file-path",
				"$FILENAME",
			},
			cwd = util.root_file({
				"biome.json",
				"biome.jsonc",
			}),
		},
		typstyle = {
			prepend_args = { "-t", "4", "-l", "120" },
		},
	},
})

vim.keymap.set({ "n", "v" }, "<leader>rf", function()
	conform.format({ async = true, lsp_format = "fallback" }, function(err, did_edit)
		if err then
			vim.notify("Fail to format", vim.log.levels.ERROR)
			return
		end
		vim.notify(did_edit and "Formatted!" or "Formatted! no changes", vim.log.levels.INFO)
	end)
end, { desc = "Reformat" })

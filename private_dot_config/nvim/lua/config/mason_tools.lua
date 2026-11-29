-- Everything Mason installs. Used by lua/plugins/lsp.lua (mason-tool-installer)
-- and scripts/bootstrap.lua (to verify the install). Servers use lspconfig names.
return {
	-- LSP servers
	"lua_ls",
	"html",
	"ts_ls",
	"tailwindcss",
	"eslint",
	"cssls",
	"emmet_ls",
	"taplo", -- TOML server and formatter
	"rust_analyzer",
	"basedpyright",
	"ruff",
	-- Formatters / linters used by conform (formatter.lua) and oxlint (lsp.lua)
	"stylua",
	"prettier",
	"eslint_d",
	"oxfmt",
	"typstyle",
	"oxlint",
}

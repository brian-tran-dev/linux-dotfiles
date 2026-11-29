local pack = require("config.pack")

pack.add({
	"neovim/nvim-lspconfig", -- server definitions (lsp/*.lua) used by vim.lsp.config/enable
	"mason-org/mason.nvim",
	"mason-org/mason-lspconfig.nvim",
	"WhoIsSethDaniel/mason-tool-installer.nvim",
	"rafamadriz/friendly-snippets",
	{ "saghen/blink.cmp", version = vim.version.range("1.*") }, -- v1 = stable; v2 is unreleased
	"Jezda1337/nvim-html-css",
	"saecki/live-rename.nvim",
	"nvim-lua/plenary.nvim",
	"rachartier/tiny-code-action.nvim",
})

-- Mason: installer + :Mason panel ------------------------------------------
require("mason").setup({
	-- WARN level: Mason's own log stays small (it was DEBUG with lazy.nvim).
	log_level = vim.log.levels.WARN,
})
vim.keymap.set("n", "<leader>pm", "<Cmd>Mason<CR>", { desc = "Mason Panel" })

-- Calls vim.lsp.enable() for every Mason-installed server (installation is below).
require("mason-lspconfig").setup({})

-- Everything Mason installs (lua/config/mason_tools.lua), in one list so
-- :MasonToolsInstallSync (used by scripts/bootstrap.sh) installs it all.
require("mason-tool-installer").setup({
	ensure_installed = require("config.mason_tools"),
})

-- Server settings ------------------------------------------------------------
vim.lsp.config("basedpyright", {
	settings = {
		python = {
			analysis = {
				diagnosticMode = "workspace",
				autoImportCompletions = true,
				typeCheckingMode = "strict",
			},
		},
	},
})

vim.lsp.config("tailwindcss", {
	settings = {
		tailwindCSS = {
			classFunctions = { "cn", "cva", "clsx" },
			experimental = {
				classRegex = {
					-- 1. Matches JSX/HTML attributes: classNameButton="bg-primary"
					[[className\w*\s*=\s*\{?\s*["'`]([^"'`]+)["'`]\}?]],

					-- 2. Matches Object properties: classNameA: "bg-primary"
					[=[className\w*\s*:\s*["'`]([^"'`]+)["'`]]=],

					-- Match whole classNames object content
					{ "classNames\\s*=\\s*\\{\\{([\\s\\S]*?)\\}\\}", "[\"'`]([^\"'`]*)[\"'`]" },

					-- Optional: non-JSX style (e.g. classNames: { ... })
					{ "classNames\\s*:\\s*\\{([\\s\\S]*?)\\}", "[\"'`]([^\"'`]*)[\"'`]" },
				},
			},
		},
	},
})

-- oxlint: prefer the project's node_modules binary.
vim.lsp.config("oxlint", {
	cmd = function(dispatchers, config)
		local exe = vim.fs.joinpath(config.root_dir, "node_modules", ".bin", "oxlint")
		if vim.fn.executable(exe) ~= 1 then
			exe = "oxlint"
		end
		return vim.lsp.rpc.start({ exe, "--lsp" }, dispatchers, { cwd = config.root_dir })
	end,
})
vim.lsp.enable("oxlint")

-- Completion: blink.cmp v1 ----------------------------------------------------
require("blink.cmp").setup({
	keymap = {
		preset = "none",
		["<C-n>"] = { "show", "select_next", "fallback" },
		["<C-A-n>"] = { "select_prev", "fallback" },
		["<C-A-k>"] = { "scroll_documentation_up", "fallback" },
		["<C-k>"] = { "select_prev", "scroll_signature_up", "fallback" },
		["<Up>"] = { "select_prev", "scroll_signature_up", "fallback" },
		["<C-A-j>"] = { "scroll_documentation_down", "fallback" },
		["<C-j>"] = { "select_next", "scroll_signature_down", "fallback" },
		["<Down>"] = { "select_next", "scroll_signature_down", "fallback" },
		["<C-l>"] = { "show_documentation", "fallback" },
		["<C-h>"] = { "hide_documentation", "fallback" },
		["<Esc>"] = { "hide_documentation", "hide", "hide_signature", "fallback" },
		["<C-c>"] = { "cancel", "hide_signature", "fallback" },
		["<Tab>"] = { "select_and_accept", "fallback" },
		["<End>"] = { "select_and_accept", "fallback" },
		["<Cr>"] = { "accept", "fallback" },
	},

	appearance = {
		nerd_font_variant = "mono",
	},

	completion = {
		documentation = {
			auto_show = true,
			update_delay_ms = 50,
			window = {
				max_height = 10,
				border = "rounded",
			},
		},
		trigger = {
			prefetch_on_insert = true,
			show_in_snippet = true,
			show_on_backspace = false,
			show_on_backspace_in_keyword = true,
			show_on_backspace_after_accept = true,
			show_on_backspace_after_insert_enter = true,
			show_on_keyword = true,
			show_on_trigger_character = true,
			show_on_insert = false,
			show_on_blocked_trigger_characters = { " ", "\n", "\t" },
			show_on_accept_on_trigger_character = true,
			show_on_insert_on_trigger_character = true,
			show_on_x_blocked_trigger_characters = { "'", '"', "(" },
		},
		list = {
			selection = { preselect = false, auto_insert = false },
		},
		ghost_text = {
			enabled = true,
			show_with_menu = true,
		},
	},

	signature = {
		enabled = true,
		trigger = {
			enabled = true,
			show_on_keyword = false,
			show_on_trigger_character = true,
			show_on_insert_on_trigger_character = true,
		},
		window = {
			max_height = 10,
			border = "rounded",
			show_documentation = true,
			scrollbar = true,
			treesitter_highlighting = true,
		},
	},

	-- nvim-html-css is an in-process LSP now, so its completions come through "lsp".
	sources = {
		default = { "lsp", "buffer", "path", "snippets" },
		per_filetype = {
			sql = { "snippets", "dadbod", "buffer" },
			mysql = { "snippets", "dadbod", "buffer" },
			plsql = { "snippets", "dadbod", "buffer" },
		},
		providers = {
			dadbod = {
				name = "Dadbod",
				module = "vim_dadbod_completion.blink",
			},
		},
	},

	fuzzy = {
		implementation = "prefer_rust_with_warning",
		sorts = { "exact", "score", "sort_text" },
	},

	cmdline = {
		keymap = {
			preset = "inherit",
			["<C-c>"] = {
				function(cmp)
					cmp.cancel()
					return false
				end,
				"fallback",
			},
			["<Cr>"] = { "accept_and_enter", "fallback" },
		},
		completion = {
			menu = { auto_show = true },
			list = {
				selection = { preselect = false, auto_insert = false },
			},
		},
		sources = { "buffer", "cmdline", "path" },
	},
})
vim.api.nvim_set_hl(0, "BlinkCmpGhostText", { fg = "#848089" })

-- CSS class/id completion, hover and definition in HTML-like files ----------
require("html-css").setup({
	enable_on = {
		"ejs",
		"html",
		"htmldjango",
		"tsx",
		"jsx",
		"erb",
		"svelte",
		"vue",
		"blade",
		"php",
		"templ",
		"astro",
	},
	handlers = {
		definition = {
			bind = "<leader>gd",
		},
		hover = {
			bind = "<leader>000",
			wrap = true,
			border = "rounded",
			position = "cursor",
		},
	},
	documentation = {
		auto_show = true,
	},
	style_sheets = {},
})

-- Rename / code actions --------------------------------------------------------
require("live-rename").setup({
	keys = {
		cancel = {
			{ "n", "<esc>" },
			{ "n", "q" },
			{ "n", "<c-c>" },
			{ "i", "<c-c>" },
			{ "v", "<c-c>" },
		},
	},
})
vim.keymap.set("n", "<leader>rn", function()
	require("live-rename").rename()
end, { desc = "Rename" })

require("tiny-code-action").setup({})
vim.keymap.set({ "n", "x" }, "<leader>la", function()
	require("tiny-code-action").code_action()
end, { desc = "List code actions" })

# color-hl — feature specs

Colors `#RGB`, `#RGBA`, `#RRGGBB` and color names with their own color. Replaces nvim-colorizer.lua with the same default behavior.

- [hex-and-names.md](hex-and-names.md) — what is matched and how it is colored.
- [rendering.md](rendering.md) — decoration provider that only touches drawn rows (closed folds skipped), shared parse cache, capped highlight groups, buffers covered.
- [lsp-colors.md](lsp-colors.md) — interaction with Neovim's built-in LSP document colors.
- [commands.md](commands.md) — `:ColorHlToggle` and options.

# Colors in Text

## color-hl (pack-local, replaces nvim-colorizer.lua)
- Colors `#RGB`, `#RGBA`, `#RRGGBB` and color names (lowercase and camelCase, e.g. `red`, `darkGreen`) in every filetype.
- Background set to the color, foreground picked for contrast — same as colorizer's defaults.
- Only rows Neovim actually draws are processed (lines inside closed folds and diff-mode folds are skipped); parse results are cached by line text in one bounded in-memory cache.
- At most 2048 highlight groups; beyond that the least-recently-used group is reused, so files with huge palettes no longer exhaust Neovim's highlight groups (E849).
- `:ColorHlToggle` toggles it.
- Details: [../pack-local/color-hl/specs/index.md](../pack-local/color-hl/specs/index.md).

## LSP document colors (built-in)
- Neovim 0.12's `vim.lsp.document_color` is on by default and colors values reported by servers (cssls, tailwindcss, lua_ls).
- color-hl still runs in those buffers (lua_ls only reports some strings); overlapping colors look identical.

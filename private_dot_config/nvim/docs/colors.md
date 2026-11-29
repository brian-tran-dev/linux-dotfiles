# Colors in Text

## color-hl (pack-local, replaces nvim-colorizer.lua)
- Colors `#RGB`, `#RGBA`, `#RRGGBB` and color names (lowercase and camelCase, e.g. `red`, `darkGreen`) in every filetype.
- Background set to the color, foreground picked for contrast — same as colorizer's defaults.
- Only visible rows are processed on redraw; results cached per line text in memory.
- `:ColorHlToggle` toggles it.
- Details: [../pack-local/color-hl/specs/index.md](../pack-local/color-hl/specs/index.md).

## LSP document colors (built-in)
- Neovim 0.12's `vim.lsp.document_color` is on by default and colors values reported by servers (cssls, tailwindcss, lua_ls).
- color-hl still runs in those buffers (lua_ls only reports some strings); overlapping colors look identical.

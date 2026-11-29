# Appearance

## Theme
- sonokai, style `shusia` (`lua/plugins/appearance.lua`).
- Terminal: transparent `Normal`, `NormalNC`, `LineNr`, `SignColumn`, `EndOfBuffer` (not in Neovide).
- Custom float colors: `NormalFloat`, `FloatBorder`, `FloatTitle`, help window colors (`init.lua`).

## Statusline (lualine)
- a: first letter of mode; b: diagnostics; c: relative filename + aerial breadcrumb (first … last symbol).
- y: macro recording status and slots (macro-slots), encoding, filetype; z: location, selection count.
- Refreshes every 50 ms.

## Other UI
- indent-blankline guides; aerial symbol outline (feeds the breadcrumb).
- twilight focus mode: `<leader>tf`.
- neoscroll smooth scrolling: `<C-j>` / `<C-k>` (normal and insert).
- Colors in text: see [colors.md](colors.md).

# Appearance

## Theme
- sonokai, style `shusia` (`lua/plugins/appearance.lua`).
- Terminal: transparent `Normal`, `NormalNC`, `LineNr`, `SignColumn`, `EndOfBuffer` (not in Neovide).
- Custom float colors: `NormalFloat`, `FloatBorder`, `FloatTitle`, help window colors (`init.lua`).

## Statusline (lualine)
- a: first letter of mode; b: diagnostics; c: relative filename + aerial breadcrumb (first … last symbol).
- y: macro recording status and slots (macro-slots), encoding, filetype; z: location, selection count.
- Refreshes every 1000 ms (lualine's default) and on lualine's events (cursor move, mode change, …); macro-slots asks for an immediate redraw when recording starts or stops and when the slot changes.

## Other UI
- indent-blankline guides; aerial symbol outline (feeds the breadcrumb).
- twilight focus mode: `<leader>tf`.
- neoscroll smooth scrolling: `<C-j>` / `<C-k>` (normal and insert).
- Colors in text: see [colors.md](colors.md).

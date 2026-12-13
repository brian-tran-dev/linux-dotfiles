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
- indent-blankline guides: the scope's guide is highlighted, without underlines on its first and last line; tabs get the guide character (`indent.tab_char`, needed because `list` is on).
- Sideways scroll markers (`init.lua`): `list` with `listchars = "tab:  ,precedes:«,extends:»"`. Tabs stay blank; `«` shows in the first column of lines with text hidden on the left (so a missing first indent guide reads as "scrolled", not as broken indentation), `»` in the last column of lines going on past the right edge. With `list`, the cursor on a tab sits at its start in Normal mode.
- Aerial symbol outline (feeds the breadcrumb).
- twilight focus mode: `<leader>tf`.
- neoscroll smooth scrolling: `<C-j>` / `<C-k>` (normal and insert).
- Scrollbar with marks on the right edge of file windows: see [scrollbar.md](scrollbar.md).
- Sticky scope lines at the top of file windows: see [sticky-scroll.md](sticky-scroll.md).
- Colors in text: see [colors.md](colors.md).

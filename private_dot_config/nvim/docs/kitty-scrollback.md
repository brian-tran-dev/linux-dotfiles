# Kitty Scrollback

## Launch
- Kitty map `ctrl+f>[` (in `~/.config/kitty/keybindings.conf`) runs the kitten from `~/.local/share/nvim/site/pack/core/opt/kitty-scrollback.nvim/python/kitty_scrollback_nvim.py`.
- If the plugin directory ever moves, update that path.

## Behavior (`lua/config/kitty_scrollback.lua`)
- Paste window does not yank to registers.
- In the scrollback buffer only: `y` (visual) and `yy` copy to the system clipboard through `kitten clipboard` (falls back to `kitty +kitten clipboard`), so the copy survives quitting Neovim.
- `q` quits back to Kitty.

## Test
- `nvim --clean --headless -l tests/kitty_scrollback.lua` checks the clipboard maps and that they stay buffer-local.

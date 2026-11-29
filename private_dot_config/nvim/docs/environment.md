# Environment

## Clipboard
- `clipboard = unnamedplus`.
- Inside a container (`/run/.containerenv`), the clipboard goes through `~/.config/opencode/helpers/clipboard.py` (host bridge) instead of OSC 52.

## Python provider
- `lua/init_python_loader.lua` bootstraps a venv at `~/.local/share/nvim/python_venv` with `uv` and points `python3_host_prog` to it.

## Neovide
- `lua/neovide.lua`: fullscreen, IME input, `<C-=>`/`<C-->`/`<C-0>` scale, `/tmp/*/screen.txt` opens at the bottom.

## Editor options (`init.lua`)
- Tabs (tabstop/shiftwidth 4, no expandtab), no wrap, numbers, cursorline, `cmdheight = 0`, `showtabline = 0`, smoothscroll.
- `.ejs` files use the `html` filetype.

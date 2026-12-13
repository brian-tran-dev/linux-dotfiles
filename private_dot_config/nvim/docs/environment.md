# Environment

## Clipboard
- `clipboard = unnamedplus`.
- Inside a container (`/run/.containerenv`), the clipboard goes through `~/.config/opencode/helpers/clipboard.py` (host bridge) instead of OSC 52.

## Python provider
- `lua/init_python_loader.lua` bootstraps a venv at `~/.local/share/nvim/python_venv` with `uv` and points `python3_host_prog` to it.

## Neovide
- `lua/neovide.lua`: fullscreen, IME input, no drop shadow on floating windows (it drew dark bands beside the scrollbar), `<C-=>`/`<C-->`/`<C-0>` scale, `/tmp/*/screen.txt` opens at the bottom.

## IBus (Vietnamese input)
- `lua/config/ibus.lua`: outside insert mode IBus is held on English (`xkb:us::eng`), so Bamboo/Telex cannot turn normal-mode keys into letters (`dd` → `đ`). Entering insert or terminal mode restores the engine used there last time.
- The engine is global to the desktop: Neovim gives it back on focus loss and on exit, and takes English again on focus gain in normal mode. An engine picked by hand in normal mode is kept on entering insert mode.
- Command-line mode (`:`, `/`) stays English; switch by hand to search Vietnamese text.
- Does nothing without `ibus`, without a reachable daemon, or headless.
- `nvim --clean --headless -l tests/ibus.lua` checks the switching with a fake `ibus`.
- kitty itself needs `GLFW_IM_MODULE=ibus` in the login environment (`~/.profile`) to receive Vietnamese at all.

## Editor options (`init.lua`)
- Tabs (tabstop/shiftwidth 4, no expandtab), no wrap, numbers, cursorline, `cmdheight = 0`, `showtabline = 0`, smoothscroll.
- `.ejs` files use the `html` filetype.

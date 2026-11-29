# Keymaps & which-key

## Leader
- `<leader>` is Space (set in `init.lua` before plugins load).

## which-key groups (`lua/plugins/whichkey.lua`)
- Top-level groups have a short label and an icon; nested groups have a label only.
- `;` Cmd, `.` Filetype (nested `.t` Toggle), `b` Buffer, `c` Conflict, `d` Diag/DB, `f` Find, `g` Goto, `i` Prev, `o` Next, `l` List, `p` Panel, `q` Quit, `r` Refactor, `s` Show, `t` Toggle, `w` Write.
- `<leader>0` (internal mappings) is hidden.
- Only mappings starting with Space, `'`, `"`, `g`, `q`, `;` are shown; `<leader>` in specs is expanded before filtering.

## General (`init.lua`)
- Insert: `jj` escape; `<C-BS>` delete word; `<C-Left>`/`<C-Right>` word motion (also in cmdline).
- `<BS>` clear search highlight; `<Esc>` in cmdline cancels.
- `<leader>ww` save, `<leader>wq` save & close, `<leader>wa` save & close all.
- `<leader>qq` close, `<leader>q1` force close, `<leader>qa` close all.
- `<leader>;;` `:`, `<leader>;l` `:lua `, `<leader>;h` `:help `, `<leader>sm` messages.
- `<leader>bh` / `<leader>bl` previous / next buffer; `<C-h>` / `<C-l>` jump back / forward.
- Read-only buffers (help, checkhealth, …): `q` and `<C-c>` close them.

## Per-feature keymaps
- See the feature docs listed in [index.md](index.md).

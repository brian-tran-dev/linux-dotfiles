# Messages, Command Line & Notifications

## ui2 (built-in)
- Enabled in `lua/config/ui.lua` with `require("vim._core.ui2").enable(...)` — replaces noice.nvim, nui.nvim and nvim-notify.
- `cmdheight = 0`; messages go to a small ephemeral window at the bottom right (`msg.targets = "msg"`), visible for 4 s.
- `:messages` (or `<leader>sm`) opens the message pager.
- `vim.notify` goes through the same message window.
- ui2 is marked experimental in 0.12; see `:help ui2`.

## LSP progress
- Core does not display LSP `$/progress`, so `lua/config/ui.lua` forwards `LspProgress` events as native progress messages (`nvim_echo` with `kind = "progress"`).
- One message per server/token, updated in place, marked done when the server reports `end`.

## Prompts
- `vim.ui.input` → snacks input; `vim.ui.select` → snacks picker (replaces dressing.nvim). Configured in `lua/plugins/finder.lua`.

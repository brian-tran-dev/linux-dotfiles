# Float window

## Placement and size
- Opens relative to the cursor (below it, or above when there is no room) using `vim.lsp.util.make_floating_popup_options`.
- Width = longest line, capped by the current window width (minus border) and `max_width`.
- Height = wrapped line count, capped by `max_height` (10 in this config).
- Border `rounded` in this config.

## Focus and closing
- The float takes focus immediately (behavior from the fork).
- It never opens for a stale answer (cursor moved, text changed, other window) or while a command line, prompt or operator is pending, so it cannot take focus unexpectedly; see [multi-server.md](multi-server.md).
- `q`, `<Esc>` and `<C-c>` close it (normal mode, buffer-local, nowait).
- Returning to the source window and moving the cursor, typing, or hiding the source buffer closes it.
- Opening a new hover closes the previous one.
- When the float closes, focus returns to the source window and the hovered-range highlight is cleared.

## Display
- Highlighted with treesitter markdown (or the source filetype for one-liners, plain text for plaintext results); 'filetype' is not set, so ftplugins don't run.
- `wrap`, `linebreak`, `conceallevel=2`, `concealcursor=n`, folds off.
- Buffer is a non-modifiable scratch buffer, wiped when hidden.

## Options
- `border`, `wrap`, `max_width`, `max_height`.

## Keymaps (loader)
- `<leader>sd` — Show docs.

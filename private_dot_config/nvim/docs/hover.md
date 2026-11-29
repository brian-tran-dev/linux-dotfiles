# Hover Docs

## pretty-hover (pack-local, replaces the nvim-pretty_hover fork)
- `<leader>sd` asks every attached hover-capable LSP client and merges the answers into one float.
- Doxygen / JSDoc / lua_ls tags become markdown: `@brief` bold, `@param`/`@tparam`/`@see`/`@retval` grouped, `@return`, `@code` blocks.
- `@note`/`@remark` (blue), `@warning`/`@throw` (yellow), `@error`/`@bug` (red) lines are colored.
- On a number literal it shows binary/octal/decimal/hex forms.
- Float opens at the cursor, is focused immediately, wraps, rounded border, max height 10.
- Close with `q`, `<Esc>` or `<C-c>`.
- Details: [../pack-local/pretty-hover/specs/index.md](../pack-local/pretty-hover/specs/index.md).

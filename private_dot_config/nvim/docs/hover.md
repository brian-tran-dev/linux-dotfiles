# Hover Docs

## pretty-hover (pack-local, replaces the nvim-pretty_hover fork)
- `<leader>sd` asks every attached hover-capable LSP client and merges the answers into one float.
- Opens when all servers have answered, or 300 ms after the first useful answer (`deadline_ms`); slower servers are cancelled and left out, so one slow or stuck server no longer delays or blocks the hover.
- Pressing `<leader>sd` again, moving the cursor, typing, or leaving the buffer/window cancels a pending hover; an answer for an old position is never shown.
- Doxygen / JSDoc / lua_ls tags become markdown: `@brief` bold, `@param`/`@tparam`/`@see`/`@retval` grouped, `@return`, `@code` blocks.
- `@note`/`@remark` (blue), `@warning`/`@throw` (yellow), `@error`/`@bug` (red) lines are colored.
- On a number literal it shows binary/octal/decimal/hex forms.
- Float opens at the cursor, is focused immediately, wraps, rounded border, max height 10.
- Code blocks keep their fence lines (shown by md-render with the language label), and their syntax colours may appear a moment later the first time a language is seen in a session (see [markdown-and-writing.md](markdown-and-writing.md)).
- Close with `q`, `<Esc>` or `<C-c>`.
- Details: [../pack-local/pretty-hover/specs/index.md](../pack-local/pretty-hover/specs/index.md).

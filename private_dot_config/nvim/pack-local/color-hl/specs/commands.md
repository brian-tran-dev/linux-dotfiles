# Commands and options

## Commands
- `:ColorHlToggle` — turn highlighting on/off globally (redraws immediately).

## Lua API
- `require("color_hl").setup(opts)`, `.toggle()`, `.attach(buf)`, `.detach(buf)`, `.is_attached(buf)`.

## Options (defaults)
- `names = true`, `RGB = true`, `RGBA = true`, `RRGGBB = true`.
- `skip_lsp_color_buffers = false`.
- `exclude_buftypes = { terminal = true, prompt = true }`.
- `max_line_len = 4000`.

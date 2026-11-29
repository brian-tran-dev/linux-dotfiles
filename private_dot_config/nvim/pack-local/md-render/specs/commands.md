# Commands, keymap, options

## Commands
- `:MdRenderToggle` — enable/disable rendering in all markdown buffers (disabling clears marks and restores `conceallevel`).
- `:MdRenderBuild` — build the Rust core (see [build.md](build.md)).
- `:MdRenderInfo` — show enabled state, active backend (rust/lua) and library path.

## Keymap (set in `lua/plugins/md-render.lua`)
- `<leader>.tm` — toggle markdown render.

## Options (`require("md_render").setup({...})`, defaults in `lua/md_render/config.lua`)
- `enabled`, `filetypes` (`{ "markdown" }`), `debounce_ms` (120), `margin` (20), `anti_conceal` (true), `conceallevel` (2).
- Element options: `heading`, `bullet`, `checkbox`, `code`, `quote`, `hr`, `link`, `callouts` — see the feature specs.
- Rendering happens in every mode (normal, insert, visual…).

## Highlight groups
- All `MdRender*` groups are defined with `default = true`, so a colorscheme or `nvim_set_hl` can override them.

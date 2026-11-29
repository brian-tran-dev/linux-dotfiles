# Code blocks

## Behavior
- Fenced blocks with ```` ``` ```` or `~~~` (3+ characters, up to 3 leading spaces); the closing fence must use the same character and be at least as long.
- Every line of the block, fences included, gets the `MdRenderCode` line background (→ `ColorColumn`).
- The opening fence is overlaid with the language label (icon from mini.icons / nvim-web-devicons when installed, then the language name); the closing fence's characters are blanked.
- An unclosed fence extends to the end of the buffer.
- Inside a block nothing else is rendered (no headings, lists, links…).

## Neovim interaction
- Neovim 0.12's markdown highlight query conceals the fence lines entirely (`conceal_lines`) when `conceallevel > 0`, so the fence label is only visible when that line is shown (cursor on it, or a query without `conceal_lines`).

## Cursor line
- Background kept; the label/blanking overlay is removed.

## Options
- `code.language_icons` — use filetype icons when an icon plugin is available.

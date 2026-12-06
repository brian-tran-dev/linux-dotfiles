# Links and rules

## Link icons
- Inline links `[text](url)`, reference links `[text][label]` / `[text][]` get `󰌹 ` in front (inline virtual text at the `[`).
- Images `![alt](src)` get `󰥶 `.
- Shortcut links `[text]` get no icon (they are concealed by Neovim but are often not links).
- Link detection uses the same inline analysis as table widths, so code spans, escapes and autolinks are respected.
- Rendered in paragraphs, headings, list items, tasks, quotes/callouts and table cells; never inside code blocks or front matter.
- The URL itself is concealed by Neovim's markdown_inline query, not by md-render.
- Hidden on the cursor line.

## Horizontal rules
- `---`, `***`, `___` (3+ of the same character, spaces allowed, up to 3 leading spaces) are overlaid with a line of `─` (`MdRenderDash` → `LineNr`).
- The line is `hr.width` characters long but never wider than the widest window showing the buffer; visible rows are re-rendered on `WinResized`.

## Front matter
- A leading `---` … `---`/`...` (YAML) or `+++` … `+++` (TOML) block is left untouched.

## Options
- `link.icon`, `link.image` — must have the same display width (table alignment adds one icon width per link).
- `hr.char`, `hr.width`.

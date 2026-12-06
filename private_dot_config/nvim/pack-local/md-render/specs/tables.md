# Tables

## Detection
- GFM pipe tables: a header row containing an unescaped `|`, followed by a delimiter row (`---`, `:--`, `--:`, `:-:` cells) with the same number of cells.
- Body rows continue while lines are non-blank and contain an unescaped `|` (and are not a heading or fence).
- Rows may omit the leading and/or trailing pipe.

## Cells
- Cells are split on unescaped `|`; `\|` stays inside the cell.
- A `|` inside a code span still splits the cell — this matches GFM and Neovim's tree-sitter parser, so the rendering agrees with the highlighting.

## Alignment
- Each cell's width = display width of its text as Neovim draws it:
  - concealed markup removed (`**`, `*`, `_`, `~~`, backticks, link `[` `](url)` / `[label]`, image `!`), entities `&nbsp; &lt; &gt; &amp; &quot; &ensp; &emsp;` count as one character;
  - wide characters (CJK, emoji, ZWJ sequences, flags) measured per grapheme cluster exactly like Neovim (tables generated from Neovim itself);
  - link/image icons added by md-render count too.
- Column width = widest cell in that column across the whole table (including rows off-screen).
- Padding is inline virtual text (the file is never modified), in its own colour so it is clear which characters md-render added (typed characters keep their normal colours):
  - cells: `table.pad_char` (default `_`) in `MdRenderTablePad` (`#cf9d1c`), placed against the cell text so the cell's own spaces stay around it:
    - left / default alignment: right after the text (`| a___ |`);
    - right (`--:`): right before the text (`| ___a |`);
    - center (`:-:`): split between both sides (`| _a__ |`);
    - blank cell: after its first space;
  - delimiter row: `-` characters in `MdRenderTableDelim` (`#cf9d1c`), inserted after the last dash of the cell (`|--` + `----` + `|`).
- Example: `| Name | Size |` / `|--|--|` / `| a | 1234 |` is shown as `| Name | Size |` / `|------|------|` / `| a___ | 1234 |`.
- Rows with fewer cells are padded for the cells they have; extra cells form their own columns.

## Conceal modes
- Treesitter highlighting active and `conceallevel >= 2` → concealed widths.
- `conceallevel == 1` → each concealed run counts as one character.
- Otherwise raw widths.
- md-render sets `conceallevel=2` (window-local) on markdown windows and restores the previous value on disable.

## Updates
- A table's rows are found when one of them is first rendered after a scan, by walking the scan up to the header and down to the last body row.
- Layout is computed once per scan, when a table first becomes visible, and cached by the table's full text (plus conceal mode and link icon width, up to 64 per buffer).
- While typing, column widths update at most every `debounce_ms` (120 ms) after the last change; the re-scan covers the edited table (it always lies between two rows that end tables, see [performance.md](performance.md)).

## Options
- `table.pad_char` — padding character for cells; must be one display cell wide (no control characters), otherwise `_` is used.
- Colours: `MdRenderTablePad`, `MdRenderTableDelim` (both `default`, so a colorscheme or `nvim_set_hl` can override them; re-applied on `ColorScheme`).

## Cursor line
- The cursor row is shown raw (Neovim does not conceal the cursor line); its padding is computed from raw widths so the rest of the row stays as aligned as possible; link icons are hidden on it.

## Known limitations
- Tabs inside a cell count as one column.
- A few exotic emphasis combinations (`_`/`*` runs touching punctuation) are measured differently from tree-sitter-markdown's quirks; on random syntax-only strings 4% differ, normal prose and the curated cases in `tests/test_inline_oracle.lua` all match.
- Tables inside block quotes or list items are not detected.

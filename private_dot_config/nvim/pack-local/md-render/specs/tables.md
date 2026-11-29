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
- Padding is inline virtual text (the file is never modified):
  - left / default alignment: spaces before the closing pipe;
  - right (`--:`): spaces after the opening pipe;
  - center (`:-:`): split between both sides;
  - delimiter row: `-` characters inserted after the last dash of the cell.
- Rows with fewer cells are padded for the cells they have; extra cells form their own columns.

## Conceal modes
- Treesitter highlighting active and `conceallevel >= 2` → concealed widths.
- `conceallevel == 1` → each concealed run counts as one character.
- Otherwise raw widths.
- md-render sets `conceallevel=2` (window-local) on markdown windows and restores the previous value on disable.

## Updates
- Layout is computed once per scan, when a table first becomes visible, and cached by the table's full text (plus conceal mode).
- While typing, column widths update at most every `debounce_ms` (120 ms) after the last change.

## Cursor line
- The cursor row is shown raw (Neovim does not conceal the cursor line); its padding is computed from raw widths so the rest of the row stays as aligned as possible; link icons are hidden on it.

## Known limitations
- Tabs inside a cell count as one column.
- A few exotic emphasis combinations (`_`/`*` runs touching punctuation) are measured differently from tree-sitter-markdown's quirks; on random syntax-only strings 4% differ, normal prose and the curated cases in `tests/test_inline_oracle.lua` all match.
- Tables inside block quotes or list items are not detected.

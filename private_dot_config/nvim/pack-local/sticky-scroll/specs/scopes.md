# Scopes

## Models
- Tried in VS Code's order (`defaultModel = outlineModel`), the first one with any scope for the buffer wins: `models = { "outline", "folds", "indent" }`.
- `:StickyScrollInfo` says which one the current window uses.
- Each scope carries a kind for its icon (rendering.md "Icons"): aerial's symbol kind, the fold's node type mapped to one, none from indentation.

## Outline (VS Code's outline model)
- aerial's symbol tree for the buffer (`require("aerial.data").get(buf).items`): LSP document symbols, else aerial's treesitter / markdown backends. Only the kinds aerial keeps (its `filter_kind`, by default classes, constructors, enums, functions, interfaces, modules, methods, structs; markdown headings), the same as the breadcrumb.
- A scope runs from the symbol's name line (`selection_range.lnum`, else `lnum`) to the end of its range (`end_lnum`).
- A child symbol on one line is skipped; a child whose name is on its parent's name line gives way to its own children (VS Code's rules).
- Children sorted by first line, the longer one first on a tie.
- Cached per aerial items table (aerial replaces it on every update, so no stale tree).
- aerial has no update event: the plugin chains onto aerial's documented `post_add_all_symbols` hook (keeping any earlier hook, returning the items unchanged) and redraws the buffer's windows when new symbols arrive. Hooked again on BufWinEnter if `aerial.setup()` replaced it.
- No aerial, or no symbols for the buffer yet: the next model. When aerial's symbols arrive later the window switches to the outline.

## Syntax folds (VS Code's folding-provider model)
- treesitter's `folds` query for the buffer's language, only for buffers treesitter already highlights (never starts a parse of its own).
- Only the captures over the lines in view (`iter_captures` from the top line to one past the bottom line), so the cost does not grow with the file.
- A capture ending at column 0 ends on the line before. Several regions on one first line: the longest. Nested by a stack.

## Indentation (VS Code's indentation model)
- A non-blank line followed by more-indented lines starts a region ending at the last more-indented non-blank line; blank lines belong to no level.
- Tabs count to the next `tabstop`.
- Each region becomes a scope one line longer (VS Code turns a folding region into a scope that way), so the closing line (`end`, `}`) is part of it.
- Whole buffer, cached per change tick; rebuilt after an edit (debounced, 150 ms). 24 ms for 100k lines.

## Edge cases
- Deviation: an indentation scope reaching the end of the file (no closing line) is kept; VS Code drops it.
- Overlapping symbols from a broken outline are taken as given; candidate search assumes siblings are sorted and do not overlap.

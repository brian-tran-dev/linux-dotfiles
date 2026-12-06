# Conflicts (`:diffConflict`)

## File list
- The side menu lists files git reports as unmerged, with their two-letter code (`UU`, `AA`, `DU`, `UD`, `AU`, `UA`, `DD`) from `git status --porcelain=v2 -z`.
- A file with no conflict markers left gets a `✓`; it stays listed until you stage it yourself.
- The plugin never stages, commits or checks out anything: you run `git add` (or your usual tool) when you are done.

## Source of truth
- The real file buffer, with git's conflict markers (`<<<<<<<`, optional `|||||||` base section, `=======`, `>>>>>>>`), is the single source of truth for both views.
- Blocks are found by a linear scan of the buffer, rerun after edits (debounced 120 ms). Partial or broken markers are ignored rather than guessed.
- Switching `:dview` keeps every block you already resolved, because both views read and write the same buffer.

## Single view (edit in place)
- The pane shows the real file buffer; you can edit anything directly, with LSP. LSP may report the markers as syntax errors until they are resolved (same as VSCode).
- Ours section: green background (`DiffViewOurs`); theirs: blue (`DiffViewTheirs`); base section (diff3/zdiff3 style), if present: dimmed (`DiffViewBase`); marker lines: `DiffViewMarker`.
- A virtual line above each `<<<<<<<` shows the actions: `<leader>ao ours │ <leader>at theirs │ <leader>ab both`.
- `<leader>ao` / `<leader>at` / `<leader>ab` with the cursor anywhere inside a block replace the whole block (markers included) with ours, theirs, or ours followed by theirs. Each accept is one undo step. Outside a block: "No conflict under cursor".
- Save with `:w` as usual.

## Multi-panel view (accept only)
- Three read-only panes: ours (left), result (middle), theirs (right), with connector gutters between them (image ribbons filled with `DiffViewOurs` / `DiffViewTheirs` when the terminal supports them, see [multi-view.md](multi-view.md)).
- Ours and theirs panes show the file with every block replaced by that side. The result pane shows resolved text, and for each unresolved block its base section if the markers have one, otherwise a one-line placeholder `⟨unresolved⟩`.
- `<leader>ao` / `<leader>at` / `<leader>ab` with the cursor on a block in any of the three panes resolve it in the real buffer; all panes re-render.
- No manual editing in this view; switch to `:dview single` to edit.
- `:w` in any of the three panes writes the real file.

## Navigation
- `<leader>j` / `<leader>k`: next / previous unresolved conflict block in the file; "No more conflicts" at the ends.

## Conflicts without text blocks
- Binary files, and files deleted on one side (`DU`, `UD`, `DD`): the main pane explains what each side did (e.g. "deleted by them, modified by us"). They are resolved outside the plugin; no keys modify them.

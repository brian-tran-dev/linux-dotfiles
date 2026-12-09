# File tree (side menu)

## Title
- `[1] Files (N)` / `[1] Conflicts (N)`: N is the number of files in the tree (every file, whatever is collapsed); see [layout.md](layout.md) "Numbered panels".

## Rows
- File row: indent, status letters (see [comparisons.md](comparisons.md)), file icon (mini.icons), name, then `+N −M` right-aligned. Renamed rows add `← old/path`.
- Folder row: indent, expand arrow (`▾` / `▸`), folder icon, name, then the folder's total `+N −M`.
- Single-child folder chains are shown on one row (`src/components/ui/`), like your previous codediff setting.
- Order: folders first, then files; each group sorted by name, case-insensitive.
- All folders start expanded.
- Conflict sessions list conflicted files with their two-letter unmerged code (`UU`, `AA`, `DU`, `UD`, `AU`, `UA`, `DD`) and a `✓` once no conflict markers are left in the file.
- Marked (read) rows have a light green background; see [marks.md](marks.md).

## Not editable
- `nomodifiable`, `readonly`, `buftype=nofile`, `winfixbuf`; insert and edit keys are mapped to no-ops so no error messages appear.

## Moving
- `j` / `k` (and arrows) move one row. The main area follows the cursor after a short delay (60 ms, `preview_debounce_ms`), so holding `j` does not diff every file on the way.
- The row already shown in the main area (remembered by path, so a refresh that adds or removes files does not confuse it) is not opened again when the cursor lands on it.
- On a file: the main area shows its diff in the current view mode.
- On a folder: the main area shows the folder summary (below).
- `<leader>j` / `<leader>k`: on a folder → next / previous row with the same parent (files or folders), skipping over its contents; on a file → next / previous sibling of its parent folder. At the end of the list nothing happens.
- `h` / `<Left>` from any row: jump to the parent folder row; on a top-level row nothing happens.
- `<CR>` / `l` / `o` / `<Right>`: on a folder, expand or collapse it; on a file, focus the diff pane.
- Right-click (any session panel may be focused):
  - On a folder: expand or collapse it. The cursor stays on its row and the main area keeps what it shows, so folders can be opened to look around; only when collapsing hides the cursor's row does the cursor move onto that folder (as with the keyboard). The rows above stay where they are.
  - On a sticky-header row: that pinned folder expands or collapses (the header float lets clicks through, so the click is mapped from the line under it back to the pinned folder).
  - On a file: like `l` — open it and focus its diff (when it is already shown, just focus it).
  - Quick repeated clicks on the same row arrive as double / triple clicks; each one toggles again.
  - A click is handled with the keys of the window it was made from, so the mapping sits on every session buffer and checks which window was clicked (`getmousepos()`); anywhere outside the tree the right button keeps its normal behaviour (popup menu, `'mousemodel'`), and in insert mode the click leaves insert mode first.

## Folding the tree
- `ca`: collapse every folder except this folder's ancestors (kept open so it stays visible) and this folder's own subtree, whose expanded/collapsed state is kept as it was. On a file, acts on its parent folder.
- `sa`: expand every folder.

## Sticky ancestor header
- When parent folders of the top visible row are scrolled out of view, they are shown in a non-focusable floating window over the top of the tree, one row per ancestor, with the same indentation and icons (like VSCode's sticky scroll).
- Height is at most half the tree window; the deepest ancestors are kept when it does not fit.
- The last header row has an underline separator.
- If the cursor would end up under the header: when the view scrolled down (mouse wheel, `CTRL-E`, `CTRL-D`, `zt`), the cursor moves to the first row below the header; when the cursor moved up into it (`k`, `gg`), the tree scrolls back so the cursor row stays visible. (Scrolling back after a wheel step used to undo the step: with three or more header rows the wheel stopped in the middle of the list.)
- The list does not scroll past its end: the last row stays at the bottom of the window (Neovim would otherwise let the wheel scroll it up to the top).
- Updated on `WinScrolled` and `CursorMoved` of the tree window, in O(depth).
- Closed together with the side menu (Ctrl+s, `:close`, or any other way the tree window goes away).

## Folder summary (main area, cursor on a folder)
- Header: folder path from the repository root, number of changed files, total `+N −M`, and "R/N read".
- One row per changed file under the folder (all depths, tree order, path relative to the folder): status letters, name, `+N −M`, and a proportional bar — green part for added lines, red for removed, scaled to the largest file in this folder.
- Renamed files show `← old/path`; read files carry the mark background.
- Read-only scratch buffer; it has no keys of its own beyond the panel keys.

## Data structure
- The tree is one flat array in display (pre-order) order; each node stores its parent index, depth and the index just past its subtree.
- Expand / collapse, next sibling (jump past the subtree), parent, "collapse others", and "mark folder" each touch one contiguous range; no recursion over the whole tree.
- Visible rows are recomputed only for the changed range; only the rows on screen get highlights (see [performance.md](performance.md)).

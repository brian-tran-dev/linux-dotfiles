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
  - On the sticky header: the folder whose name was clicked collapses (a click on a slash or after the last name picks the name before it) and the cursor moves onto it, scrolling it into view below the header; a click on a blank header row does nothing. The header float lets clicks through, so the click is mapped from the clicked row and column of the tree window (`getmousepos()`: `winrow` without the winbar, `wincol`) back to that folder.
  - On a file: like `l` — open it and focus its diff (when it is already shown, just focus it).
  - Quick repeated clicks on the same row arrive as double / triple clicks; each one toggles again.
  - A click is handled with the keys of the window it was made from, so the mapping sits on every session buffer and checks which window was clicked (`getmousepos()`); anywhere outside the tree the right button keeps its normal behaviour (popup menu, `'mousemodel'`), and in insert mode the click leaves insert mode first.

## Folding the tree
- `ca`: collapse every folder except this folder's ancestors (kept open so it stays visible) and this folder's own subtree, whose expanded/collapsed state is kept as it was. On a file, acts on its parent folder.
- `sa`: expand every folder.

## Sticky ancestor header
- Always shown over the top of the tree while the tree has folders: a non-focusable floating window with every folder of the cursor row, outermost first, as one path ending with a slash like folder rows: `src/page/app/customer/pay/`. It never leaves a folder out, whether or not the folder rows are on screen. The file itself is not part of it (it is the cursor row); on a top-level row (no folders) it is blank.
- Path text, not tree rows: folder names in `DiffViewStickyPath` (the directory colour), the slashes bold in `DiffViewStickySlash` (a different colour). Folder chains shown as one tree row (`src/components/ui/`) are separate names in the path.
- A path wider than the tree wraps after a slash onto more rows; a name wider than a whole row is cut over rows (it starts on the row it follows when a fair part of that row is left).
- Height follows the cursor row's path: as many rows as it needs, at least one (a blank row on a top-level row, so the header does not come and go). Only a window too short for the path plus the cursor row shortens it (outermost folders behind `…/`).
- At the top of the list it sits on blank rows above the first row (virtual lines), so it hides none of the first rows when you get there. Scrolling up (`CTRL-Y`, mouse wheel) reaches them; arriving at the top another way (`gg`, a restored view, the first render) shows as many as the header needs, and the tree keeps them across redraws (expand / collapse). While they are on screen they are never dropped: a header that gets shorter there keeps a blank row instead of the list moving up; one that gets taller covers the first rows like anywhere else (unless the cursor is under it, below).
- The last header row has an underline separator.
- It never covers the cursor:
  - The cursor ended up under it — `k` onto it, a jump (`gg`, `<leader>k`, a picked file), or the header growing over the cursor's row: the list scrolls by just the rows needed to bring the cursor out right below it, the cursor staying on its row. `k` at the header's bottom edge scrolls one row; `k` onto a row whose path needs more rows scrolls those rows too (landing on the second row from the bottom of the taller header scrolls two).
  - Getting shorter only uncovers rows; the list does not move. `j` never scrolls the list back (unless a header growing by two rows or more covers the cursor).
  - The view scrolled down without the cursor (mouse wheel, `CTRL-E`, `CTRL-D`, `zt`) and left it under the header: the cursor moves to the first row below it. Only a real downward move of the first row counts: when something else hides the blank rows above row 1 (a restored view), they are shown again instead of moving the cursor.
- The list does not scroll past its end: the last row stays at the bottom of the window (Neovim would otherwise let the wheel scroll it up to the top). The window's height here is its text rows (the `[1] Files (N)` winbar is not one of them; counting it let the list scroll one row past its end and jump back on the next `k`).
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

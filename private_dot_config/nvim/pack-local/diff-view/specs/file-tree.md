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
  - On the sticky header: the folder whose name was clicked collapses (a click on a slash or after the last name picks the name before it) and the cursor moves onto it, scrolling it into view. The header float lets clicks through, so the click is mapped from the line and window column under it back to that folder.
  - On a file: like `l` — open it and focus its diff (when it is already shown, just focus it).
  - Quick repeated clicks on the same row arrive as double / triple clicks; each one toggles again.
  - A click is handled with the keys of the window it was made from, so the mapping sits on every session buffer and checks which window was clicked (`getmousepos()`); anywhere outside the tree the right button keeps its normal behaviour (popup menu, `'mousemodel'`), and in insert mode the click leaves insert mode first.

## Folding the tree
- `ca`: collapse every folder except this folder's ancestors (kept open so it stays visible) and this folder's own subtree, whose expanded/collapsed state is kept as it was. On a file, acts on its parent folder.
- `sa`: expand every folder.

## Sticky ancestor header
- Follows the cursor row (not the top row of the window): once one of its folders is scrolled out above the window, a non-focusable floating window over the top of the tree shows all of that row's folders, outermost first, as one path ending with a slash like folder rows: `src/page/app/customer/pay/`. That includes folders still on screen, so the path is complete. The file itself is not part of it (it is the cursor row).
- Path text, not tree rows: folder names in `DiffViewStickyPath` (the directory colour), the slashes bold in `DiffViewStickySlash` (a different colour). Folder chains shown as one tree row (`src/components/ui/`) are separate names in the path.
- A path wider than the tree wraps after a slash onto more rows, at most `sticky_max_lines` (default 3) and at most half the tree window; when it still does not fit, the outermost folders are dropped behind `…/` so the folders nearest the file stay. A name wider than a whole row is cut over rows (it starts on the row it follows when a fair part of that row is left).
- No header while every folder of the cursor row is on screen, or on a top-level row (no folders).
- The last header row has an underline separator.
- The header never covers the cursor, and `j` / `k` never make the list jump: a path taller than the rows above the cursor is shortened to those rows (outermost folders behind `…/`) instead of scrolling the list, and grows back to the whole path as the cursor moves away from the top. Only with the cursor on the first row does the header need room:
  - the view scrolled down without the cursor (mouse wheel, `CTRL-E`, `CTRL-D`, `zt`) and left it there: the cursor moves to the first row below the header;
  - the cursor moved up one row (`k`): the list scrolls back one row (one more than Neovim's own, on the press that brings the header in);
  - the cursor jumped there (`gg`, `<leader>k`, a picked file): the list scrolls for the whole path.
- Scrolling back after a wheel step used to undo the step (the wheel stopped in the middle of the list), and a header growing over the cursor used to scroll the list back several rows on one `k`.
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

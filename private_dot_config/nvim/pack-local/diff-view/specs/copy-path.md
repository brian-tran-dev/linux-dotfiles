# Copy path (`y`)

## Modal
- `y` on a tree row opens a small floating window centred over the tree, titled "Copy path".
- Four choices in a 2×2 grid, each a dimmed label over the value it would copy:
  - top-left, "Relative": relative path from the repository root (`src/components/Button.tsx`)
  - top-right, "Absolute": absolute path (`/home/…/src/components/Button.tsx`)
  - bottom-left, "Name, with .ext": file name with extension (`Button.tsx`)
  - bottom-right, "Name, no .ext": file name without extension (`Button`)
- Folders label both bottom cells "Folder name".
- The selected cell is highlighted (`DiffViewModalSelected`); the top-left cell is selected first.
- Long values are shortened in the middle with `…` for display; the full value is copied.

## Keys inside the modal
- `h` / `l`, `<Left>` / `<Right>` — move between columns.
- `j` / `k`, `<Down>` / `<Up>` — move between rows.
- `<CR>` or `o` — copy the selected value and close.
- `<Esc>` or `q` — close without copying; leaving the window also closes it.

## Copying
- The value goes to the system clipboard (`+`) and Vim's default register (`"`), then a notification shows "Copied: <value>".
- If no clipboard provider is available, only `"` is set and the notification says so.
- Folders: same four choices; "file name without extension" is the folder name.
- Renamed files copy the new path.
- The real path is copied as-is (control characters are only cleaned for display).

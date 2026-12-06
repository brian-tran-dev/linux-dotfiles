# Read marks

## Keys (file tree)
- `mv` — mark as read: the file under the cursor, or every file inside the folder under the cursor (also inside collapsed folders).
- `md` — remove marks: the file, or every file inside the folder.
- `mc` — clear all marks.
- `ma` — mark every file.

## Look
- Marked file rows get a light green background on the whole row (`DiffViewMarked`).
- A folder whose files are all marked gets the same background; a folder with some marked files gets it on the folder name only (`DiffViewMarkedPartial`).
- The folder summary header shows "R/N read", and read rows carry the background there too.
- The green is derived from your colour scheme (green blended toward the background) because your `Normal` background is transparent; it is recomputed on `ColorScheme`. Override with `nvim_set_hl`.

## Identity and auto-clear
- A mark is stored as path + a fingerprint of that file's diff: the old side's blob id and the new side's content hash.
- On refresh, a marked file whose diff changed loses its mark automatically. Working-tree files are checked with `fs_stat` (size, mtime) first and confirmed with a content hash only when the stat changed, so touching a file without changing it keeps the mark.
- Because the fingerprint describes the diff itself, a mark shows in any comparison where that file has the identical diff.

## Lifetime
- In memory only; nothing is written to disk.
- Survives `:diffToggle` (hide / restore) and replacing the session with another kind.
- Wiped by `:dend`. Lost when Neovim exits.

## Implementation
- Marks are a set keyed by path; each folder node keeps a count of marked files below it, updated along the ancestor chain (O(depth)) on every change, so "folder fully read" is O(1).
- Marking a folder walks its contiguous subtree range in the flat tree array.

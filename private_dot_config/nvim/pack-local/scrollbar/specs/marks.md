# Marks

## Kinds
- Diagnostics: one mark per line, the most severe kind (error, warn, info, hint). Updated on `DiagnosticChanged`.
- Git changes: gitsigns hunks (`get_hunks`) as ranges (added, changed) or a line (deleted), updated on `User GitSignsUpdate`. Nothing without gitsigns.
- Search matches: lines matching the last search pattern while it is highlighted (`hlsearch` on and not cleared by `:nohlsearch`), with `ignorecase` / `smartcase` applied as a search would. Cleared by `:nohlsearch`.
- Cursor: the cursor line, per window.

## Search scanning
- A new pattern (or `hlsearch` coming back) is noticed when nothing is pending (`SafeState`) and scanned at once; edits re-scan once typing pauses, never per keystroke.
- Lines are matched with `vim.regex` (C), 4000 lines per event-loop turn, so typing is never blocked by a big buffer; a newer scan cancels the running one.
- At most 10000 matching lines (beyond that the marks blur together).

## State
- Marks are kept per buffer, only for buffers shown with a bar, with a version that windows use to recompute positions only after a change. Forgotten when the buffer is deleted.
- Mark positions are counted once per change (geometry.md) and scaled to each bar's height.

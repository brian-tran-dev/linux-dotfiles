# Quotes and callouts

## Block quotes
- Lines starting with `>` (up to 3 spaces of indent) are quotes.
- Every `>` in the leading `>`/space prefix is overlaid with `▋` (`MdRenderQuote` → `@markup.quote`), so nested quotes show several bars.

## Callouts
- A quote line `> [!TYPE]` (optionally followed by a title) starts a callout; following quote lines (until a non-quote or blank line) belong to it.
- `[!TYPE]` is overlaid with the type's icon and its name in title case (e.g. `󰋽 Note`); text after `]` is kept.
- Bars of all lines of the callout use the callout color.
- Types (case-insensitive) and colors:
  - note, abstract/summary/tldr, info, todo → `MdRenderNote` (→ `DiagnosticInfo`)
  - tip, success/check/done → `MdRenderTip` (→ `DiagnosticOk`)
  - important, example → `MdRenderImportant` (→ `DiagnosticHint`)
  - warning, question/help/faq → `MdRenderWarning` (→ `DiagnosticWarn`)
  - caution, failure/fail/missing, danger/error, bug → `MdRenderCaution` (→ `DiagnosticError`)
  - quote/cite → `MdRenderQuote`
  - unknown names use the note style.

## Cursor line
- Raw text shown on the cursor line.

## Options
- `quote.icon` — bar character.
- `callouts[id] = { icon = "...", hl = "Group" }` — ids as listed in `lua/md_render/scan.lua` (`CALLOUTS`).

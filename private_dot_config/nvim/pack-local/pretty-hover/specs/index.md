# pretty-hover — feature specs

LSP hover window that merges every attached server and renders doxygen/JSDoc tags as markdown.
Replaces the `brian-tran-dev/nvim-pretty_hover` fork.

- [multi-server.md](multi-server.md) — asks every hover-capable client, merges answers (300 ms deadline after the first non-empty answer, cancelling, stale answers dropped), highlights the hovered range.
- [doc-tags.md](doc-tags.md) — doxygen / JSDoc / lua_ls tag to markdown conversion and keyword coloring.
- [number-formats.md](number-formats.md) — binary/octal/decimal/hex view of the number under the cursor.
- [float-window.md](float-window.md) — window placement, size, focus, closing keys and options.

# md-render — feature specs

Fast markdown renderer replacing render-markdown.nvim. Loaded by `lua/plugins/md-render.lua`.

- [headings.md](headings.md) — ATX headings: level icon over the `#` marker, tinted line background.
- [checkboxes.md](checkboxes.md) — task list states `[ ]` `[.]` `[x]` `[X]` `[o]` `[-]` shown as icons.
- [lists.md](lists.md) — bullet markers replaced by level-dependent bullet icons.
- [code-blocks.md](code-blocks.md) — fenced code blocks: background, language label, visible fence lines, code colours prepared when idle.
- [quotes-callouts.md](quotes-callouts.md) — block quote bars and `> [!NOTE]`-style callouts.
- [tables.md](tables.md) — pipe tables with aligned columns (conceal-aware, wide-char aware), added characters in their own colour.
- [links.md](links.md) — icons in front of links and images; horizontal rules.
- [performance.md](performance.md) — viewport rendering, incremental re-scan, buffer tracking, caching, cursor handling, treesitter tuning, numbers.
- [rust-core.md](rust-core.md) — the Rust library, its FFI protocol, the Lua fallback and the tests that keep them identical.
- [build.md](build.md) — `:MdRenderBuild`: offline build, temporary target dir, what ends up on disk.
- [commands.md](commands.md) — user commands, keymap and options.

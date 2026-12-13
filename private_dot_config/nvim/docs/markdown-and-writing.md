# Markdown & Writing

## md-render (pack-local, replaces render-markdown.nvim)
- Renders headings, checkboxes, bullets, code blocks, quotes/callouts, horizontal rules, link icons and aligned tables in all modes.
- Checkbox states: `[ ]`/`[.]` unchecked, `[x]`/`[o]` checked, `[-]` due.
- Table columns align using the visible width after hidden markup (`**`, backticks, link URLs), including CJK/emoji.
- Characters md-render adds to tables are coloured `#cf9d1c` (groups `MdRenderTablePad` / `MdRenderTableDelim`): cell padding is `_` right after the text (`| a___ |`; before it for right-aligned columns, split for centred ones), delimiter rows get extra `-`. Option `table = { pad_char = "_" }`.
- Code block fence lines stay visible: the opening line shows the language label, the closing line is an empty code-coloured line (Neovim's markdown query used to hide both lines; md-render installs a copy without `conceal_lines`, which also removes a typing slowdown in long files). This applies to every markdown buffer, LSP hover floats included.
- Opening a file never waits for code-block highlighting: the first time a language appears in a session, its block is shown plain and gets its colours a moment later, once you stop typing for 100 ms.
- Only visible lines are rendered; after an edit only the changed part of the file is re-scanned (at most every 120 ms while typing); cursor moves do no layout work. Saving or reloading the file keeps rendering in sync.
- Rust core (`pack-local/md-render/lib/libmd_render_core.so`) with an identical pure-Lua fallback.
- `<leader>.tm` / `:MdRenderToggle` toggle, `:MdRenderInfo` shows the active backend, `:MdRenderBuild` rebuilds the Rust library (temp build dir, removed afterwards).
- Details: [../pack-local/md-render/specs/index.md](../pack-local/md-render/specs/index.md).

## Formatting
- Markdown is formatted with prettier (`<leader>rf`), see [formatting.md](formatting.md).

## Writer mode
- vim-pencil soft wrap is enabled from `ftplugin/markdown.lua`, `text.lua`, `typst.lua` and `tex.lua`.
- Markdown soft-wraps in every window it is shown in, also when the file was first loaded without one (an LSP jump, a picker preview, `:badd`) and in floats: the ftplugin re-applies pencil's soft mode on `BufWinEnter` while it is on for the buffer.
- `<leader>.tp` toggles pencil in those filetypes; off stays off when the buffer is shown again.
- In diff-view (both views) markdown panes soft-wrap too, see [git.md](git.md).
- `nvim --clean --headless -l tests/markdown_wrap.lua` checks the ways a markdown file can be opened, `TogglePencil`, and that code windows are untouched.
- TeX: `<leader>.c` saves and compiles with `lualatex`; twilight focus mode is enabled.

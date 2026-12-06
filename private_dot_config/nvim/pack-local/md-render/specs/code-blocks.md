# Code blocks

## Behavior
- Fenced blocks with ```` ``` ```` or `~~~` (3+ characters, up to 3 leading spaces); the closing fence must use the same character and be at least as long.
- Every line of the block, fences included, gets the `MdRenderCode` line background (→ `ColorColumn`).
- The opening fence is overlaid with the language label (icon from mini.icons / nvim-web-devicons when installed, then the language name); the closing fence's characters are blanked.
- An unclosed fence extends to the end of the buffer.
- Inside a block nothing else is rendered (no headings, lists, links…).

## Fence lines (Neovim interaction)
- Neovim 0.12's markdown highlights query hides fence lines completely (`conceal_lines`) at `conceallevel > 0`, and using it costs work proportional to the buffer on every change (see [performance.md](performance.md)).
- `setup()` installs a copy of the markdown highlights query without any `conceal_lines` directive (`lua/md_render/ts.lua`): fence lines stay visible; the backticks and the language name are still concealed (`conceal`), so the opening fence shows md-render's label and the closing fence an empty code-coloured line.
- The copy is built from the files Neovim itself would load (`vim.treesitter.query.get_files`, so `; extends` / `; inherits` files from nvim-treesitter or elsewhere are kept), edited with a small query lexer (comments and strings are skipped), and only installed when the expected directive is found. Applies to every markdown buffer, LSP hover floats included, whether md-render is enabled or not.

## Code colours (injected languages)
- The first time a language is highlighted in a session, tree-sitter compiles its queries on the main thread (cpp ~270 ms, javascript ~85 ms, bash ~55 ms); a file with blocks in many languages used to freeze for most of a second on open.
- The markdown injections query gets a predicate on the code-block language, `(#md-render-ready? @injection.language)`, registered with `vim.treesitter.query.add_predicate`:
  - the language name is resolved like Neovim does for injections (lower case, `-` → `_`, parser name or filetype via `vim.treesitter.language.get_lang`);
  - ready this session, or no installed parser → the block is injected as before;
  - otherwise the language is queued and the block stays plain for now.
- Preparation runs only when no key has been pressed for 100 ms (`vim.on_key`), one query per step (`vim.treesitter.language.add`, then the `highlights`, `injections` and `folds` queries, the ones the highlighter, the child parser and `vim.treesitter.foldexpr()` compile), each step in a later main-loop iteration so pending input goes first.
- Languages a prepared language injects by name (`#set! injection.language "x"`, e.g. html → javascript, css) are prepared before it is marked ready, so the re-injected block does not compile them during a redraw either.
- When a language is ready, each buffer that skipped it is invalidated (`LanguageTree:invalidate()`, trees kept) and redrawn, which re-runs injections: colours appear a moment after opening, the first time per session only.
- Only buffers with an active treesitter highlighter are deferred; other parsers (string parsers, buffers without highlighting) are injected immediately, as before.
- Bounded: the queue holds each installed language at most once; the name-resolution memo is reset at 256 entries.

## Cursor line
- Background kept; the label/blanking overlay is removed.

## Options
- `code.language_icons` — use filetype icons when an icon plugin is available.

## Edge cases
- Label icons are cached by info string; the cache is reset when it reaches 256 entries (info strings are buffer text).

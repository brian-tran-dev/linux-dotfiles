# Block headers

## Behavior
- One virtual line is shown above the first line of every function, class and method.
- The text describes the most recent commit that touched any line of that block.
- If any line in the block has unsaved or uncommitted changes, the header shows `You • Uncommitted changes`.
- Only multi-line blocks get a header; one-line definitions are skipped.
- Blocks nested inside other blocks (methods inside classes) each get their own header.

## Block detection
- Uses the buffer's treesitter tree; languages without an installed parser show no headers.
- Named definitions: function/method/constructor/class/interface/enum declarations, Python `class_definition`/`function_definition` (via `decorated_definition` when decorated), Rust `fn`/`struct`/`enum`/`trait`/`impl`/`mod`, Go `func`/method/`type`, C/C++ functions, classes and structs, Ruby methods/classes/modules.
- Anonymous functions count only when bound to a name: JS/TS `const f = () => {}`, object/class field functions, Lua `M.f = function() end` and table fields.
- Decorators and Java annotations are part of the block, so the header sits above them.

## Rendering
- Only blocks starting inside the visible window range (plus one screen above and below) are rendered.
- Newly visible blocks are rendered on `WinScrolled`; already rendered headers are reused.
- All headers are re-rendered after each blame refresh.
- On the cursor line the header is merged into the current-line blame (see [current-line.md](current-line.md)).

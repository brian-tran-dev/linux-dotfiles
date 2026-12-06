# Doc tags to markdown

## Tag recognition
- A tag is a word starting with `@` or `\` (`@param`, `\param`).
- Also matches emphasized forms produced by servers: `*@param*` (ts_ls) and `@*param*` (lua_ls).
- Suffixes are kept apart: `@param[in]`, `@code{.lua}`.
- Leading indentation before a tag is dropped.

## Conversions
- `@class Foo` → `### Foo` followed by an empty line.
- `@brief text` → `**text**`, then an empty line before the next text line.
- `@brief` alone → the next text line is bolded.
- `@li item` → `- item`.
- `@param`, `@tparam`, `@see`, `@retval` → grouped under `---` + **Parameters** / **Types** / **See** / **Return Value** (title only once per hover); the name is shown as `` `name` ``.
- `@return` / `@returns` → empty line, then `**Return** …`.
- `@code{lang}` … `@endcode` → fenced code block (language defaults to the source buffer's filetype).
- `@ref`, `@c`, `@name`, `@a` → next word in `**bold**` (or `` `code` `` inside a bold line); trailing punctuation stays outside.
- HTML links `<a href="url">text</a>` (escaped or not) → `[text](url)`.
- `<hr>` → `---`.

## Keyword coloring
- `@error`, `@bug` → `ERROR`/`BUG` colored `#DC2626` (group `PHerror`).
- `@warning`, `@thread_safety`, `@throw(s)` → colored `#FBBF24` (group `PHwarning`).
- `@remark`, `@note`, `@notes` → colored `#4FC1FF` (group `PHinfo`).
- Only the keyword is colored; `hl.<kind>.line = true` colors the whole line.
- Groups are defined with `default = true` and re-defined on `ColorScheme`.

## Fixes carried over from upstream
- `nil`, empty string and empty list input produce no output.
- `&nbsp;` → space, `` \` `` → `` ` ``, `\-` list markers → `- `, `\*` → `*`.
- ```` ```text ```` fences from some servers are removed.
- A result that is a single fenced line collapses to that line, highlighted as the source filetype.

## Code blocks
- Lines inside fenced code blocks are passed through untouched (indentation and spacing preserved).

## Performance
- Tag and reference detection runs only on lines that contain `@` or `\`; HTML/backslash unescaping only on lines that contain `\` or `<`. Output is identical, prose lines are much cheaper (78k words: about 2x faster).

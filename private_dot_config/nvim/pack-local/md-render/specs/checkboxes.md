# Checkboxes

## Behavior
- A list item (`-`, `*`, `+`, `1.`, `1)`) followed by `[c]` and a space or end of line is a task.
- The marker and box (`- [x]`) are concealed and replaced by one inline icon; the space and task text follow it.
- States (same as the previous render-markdown config):
  - `[ ]`, `[.]` → `󰄱` (`MdRenderUnchecked` → `@markup.list.unchecked`)
  - `[x]`, `[X]`, `[o]` → `󰱒` (`MdRenderChecked` → `@markup.list.checked`)
  - `[-]` → `󰥔` (`MdRenderTodo` → `@markup.raw`)
- Any other character inside the brackets is left as plain text.

## Cursor line
- Raw `- [x]` text is shown on the cursor line.

## Options
- `checkbox.states[char] = { icon = "...", hl = "Group" }` — add or change states.

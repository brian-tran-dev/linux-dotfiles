# Lists

## Behavior
- Unordered markers `-`, `*`, `+` are overlaid with a bullet icon chosen by nesting level: `●`, `○`, `◆`, `◇`, then repeating.
- Nesting level = number of leading tabs + leading spaces / 2 (works with tab-indented lists).
- Ordered markers (`1.`, `2)`) are left as-is.
- Links inside list items get link icons.

## Cursor line
- Raw marker shown on the cursor line.

## Highlights
- `MdRenderBullet` → `@markup.list`.

## Options
- `bullet.icons` — list of icons cycled by level.

# Headings

## Behavior
- ATX headings `#` … `######` (up to 3 leading spaces, followed by a space/tab or end of line).
- The `#` run plus the following space is overlaid with the level icon (`󰲡 󰲣 󰲥 󰲧 󰲩 󰲫`), right-aligned inside the marker so the heading text does not move.
- The whole screen line gets a background tinted from the heading color (`MdRenderH<n>Bg`).
- Links inside the heading get link icons (see [links.md](links.md)).
- Setext headings (`===` / `---` underlines) are not rendered as headings; a `---` underline renders as a horizontal rule.

## Cursor line
- On the cursor line the icon is removed (raw `##` visible); the background stays.

## Highlights
- `MdRenderH1`…`MdRenderH6` link to `@markup.heading.<n>` (fallback `Title`).
- `MdRenderH<n>Bg` is computed by blending the heading color with `Normal`'s background (18%); recomputed on `ColorScheme`.

## Options
- `heading.icons` — list of six icon strings.

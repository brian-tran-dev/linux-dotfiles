# Hex colors and names

## Hex
- `#RGB` → each digit doubled (`#fff` → `#ffffff`).
- `#RGBA` → RGB multiplied by alpha (`#f008` → `#880000`), same as colorizer.
- `#RRGGBB` → as written.
- `#RRGGBBAA` and other lengths are not matched (colorizer default `RRGGBBAA = false`).
- The `#` must not follow a letter/digit, and the color must not be followed by a letter/digit.

## Names
- Names come from `nvim_get_color_map()` (`red`, `LightBlue`, `Grey50`, …).
- Matched in lowercase (`lightblue`) and in the map's own camel case (`LightBlue`); all-uppercase (`LIGHTBLUE`) is not matched.
- Only whole alphanumeric words: `reddish` and `credit` do not match `red`.
- Names inside a hex match are ignored.

## Coloring
- Background = the color; foreground = `Black` on bright colors and `White` on dark ones.
- Brightness uses `(0.299 R + 0.587 G + 0.114 B) / 255 > 0.5` (colorizer's formula).
- One highlight group per color: `ColorHl_<rrggbb>`, redefined after `:colorscheme`; at most 2048 groups, then the least-recently-used one is reused (see [rendering.md](rendering.md)).

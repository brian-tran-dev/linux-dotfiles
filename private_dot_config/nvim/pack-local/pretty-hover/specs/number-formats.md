# Number formats

## Behavior
- Used when no hover is available: if the word under the cursor is a number, a float shows it in four bases.
- Output:
  - `### Number types:`
  - `---`
  - `Binary: 0b…`, `Octal: 0o…`, `Decimal: …`, `Hexadecimal: 0x…`
- Binary, octal and hex digits are grouped by 4 from the right; decimal by 3 (`1 234 567`).

## Accepted literals
- Decimal `255`, hex `0xFF`, binary `0b1010`, octal `0o17` (case-insensitive).
- `_` separators (`1_000`) and C suffixes `u`/`l` (`10ul`, `0xFFu`).
- A leading `-` is ignored (magnitude is shown).
- Values ≥ 2^53 are rejected, since they cannot be represented exactly.

## Options
- `number_formats = true` — set to `false` to disable the fallback.

## Upstream difference
- Upstream detected the base incorrectly, so hex/binary/octal literals never worked; this version parses them.

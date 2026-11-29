# Commands & options

## Commands and keymaps
- `:GitLensToggle` — turn all blame virtual lines on/off (clears marks when off, re-blames when on).
- `<leader>tb` — "Toggle git blame" (defined in `lua/plugins/git-lens.lua`).

## Setup options
- `enabled` (default `true`) — start enabled.
- `max_lines` (default `20000`) — skip larger buffers.
- `debounce_ms` (default `150`) — delay before re-blaming after edits.
- `cache_threshold_ms` (default `50`) — persist blame results slower than this.
- `margin` (default `1.0`) — screens of extra lines rendered above/below the view for block headers.

## Highlight groups
- `GitLensBlock` — block headers (default link: `Comment`).
- `GitLensCurrent` — current-line blame (default link: `Comment`).
- Defaults are re-applied on `ColorScheme`; override them with `nvim_set_hl` after setup.

## Tests
- `XDG_CACHE_HOME=$(mktemp -d) nvim --clean --headless -l pack-local/git-lens/tests/git_lens_spec.lua`
- Builds a temporary repo with two authors and checks headers, current-line text, dedupe, uncommitted edits, toggle, cache encoding and non-git files.

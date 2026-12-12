# Commands & options

## Commands and keymaps
- `:GitLensToggle` — turn all blame virtual lines on/off (clears marks when off; when on, re-blames buffers shown in windows, others on their next `BufEnter`).
- `<leader>tb` — "Toggle git blame" (defined in `lua/plugins/git-lens.lua`).
- `require("git_lens").pause(buf)` / `resume(buf)` — hide blame lines for one buffer and bring them back; diff-view pauses buffers shown in its diff panes so blame lines don't mix with deleted lines.

## Setup options
- `enabled` (default `true`) — start enabled.
- `max_lines` (default `20000`) — skip larger buffers; a buffer growing past it drops its marks.
- `debounce_ms` (default `150`) — delay before remapping after edits and before the HEAD check on enter/focus/write.
- `cache_threshold_ms` (default `50`) — persist blame results slower than this.
- `margin` (default `1.0`) — screens of extra lines rendered above/below the view for block headers.

## Highlight groups
- `GitLensBlock` — block headers (default link: `Comment`).
- `GitLensCurrent` — current-line blame (default link: `Comment`).
- Defaults are re-applied on `ColorScheme`; override them with `nvim_set_hl` after setup.

## Tests
- Run each from the config root: `XDG_CACHE_HOME=$(mktemp -d) nvim --clean --headless -l pack-local/git-lens/tests/<file>`.
- `git_lens_spec.lua` — temporary repo with two authors: headers, current-line text, dedupe, uncommitted edits, toggle, cache encoding, non-git files.
- `blame_spec.lua` — `--incremental` parser equals the porcelain mapping (several commits, rename, boundary lines, no final newline); load, hardened argv, cache by (HEAD, path), damaged entries; remap unit cases and remap equals `git blame --contents` on 32 edits (with and without a final newline).
- `refresh_spec.lua` — no process on edits; remap through insert/delete/change/undo; re-blame on `FocusGained`/`BufWritePost`/`BufEnter` after a commit; non-repo and untracked files spawn nothing on edits; superseded load killed and ignored; no stale header rows; `max_lines` growth; detach closes timers; enable attaches only shown buffers.
- `indent_spec.lua` — text at the indentation (cursor line, method header, top level, blank line), sideways scroll (shrinks, then pinned), narrow window cap; with indent-blankline installed: its guides and highlights copied, its redraws followed through the hook, its cut on sideways scroll.
- `blocks_spec.lua` — binary-search block search and scroll coverage equal the previous full walk (generated C and Lua, plugin sources).
- `lib/helpers.lua` — shared setup (runtimepath, checks, throwaway repos, `vim.system` spy).

# git-lens — feature specs

Git blame shown as virtual lines, IDE code-lens style.

- [block-headers.md](block-headers.md) — one line above each function/class/method with its most recent change.
- [current-line.md](current-line.md) — blame of the cursor line shown above it, deduplicated with block headers.
- [display-format.md](display-format.md) — "author, relative time • commit summary" text and placement rules.
- [async-blame.md](async-blame.md) — asynchronous `git blame` of HEAD, in-process remapping of edits, HEAD checks and the disk cache.
- [commands-options.md](commands-options.md) — `:GitLensToggle`, `<leader>tb`, setup options and highlight groups.

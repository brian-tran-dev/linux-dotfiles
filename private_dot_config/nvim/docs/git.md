# Git

## gitsigns (`lua/plugins/gitsigns.lua`)
- Default gitsigns setup: change signs in the sign column, hunk actions via `:Gitsigns`.

## git-lens (pack-local)
- Blame as virtual lines, IDE code-lens style: `author, relative time • commit summary` (no hash).
- One line above each function/class/method with its most recent change (treesitter; no headers without a parser).
- One line above the cursor line with that line's blame; hidden duplicate when the block header is the same commit.
- Lines start at the first code column and do not scroll horizontally.
- Unsaved edits show `You • Uncommitted changes`.
- Blames the committed file once per HEAD commit (local git only: no prompts, no network, no locks); edits are mapped onto that blame inside Neovim, so typing never runs git.
- HEAD is re-checked on `BufEnter`, `FocusGained` and save; files outside a repo or untracked run no git on edits.
- `<leader>tb` / `:GitLensToggle` toggles it.
- Details: [../pack-local/git-lens/specs/index.md](../pack-local/git-lens/specs/index.md).

## codediff.nvim
- `:CodeDiff` opens an inline diff with a tree explorer.
- View: `q` quit, `<C-l>`/`<C-h>` next/prev hunk, `<leader>of`/`<leader>if` next/prev file, `-` stage, `t` layout, `g?` help.
- Conflicts: `<leader>ct`/`co`/`cb`/`cx` accept theirs/ours/both/discard (uppercase = whole file), `<leader>ox`/`<leader>ix` next/prev conflict.

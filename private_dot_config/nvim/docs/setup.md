# Setup on a New Machine

## Steps
- `chezmoi apply` brings the config (including `nvim-pack-lock.json` and kitty's keybindings).
- Run `~/.config/nvim/scripts/bootstrap.sh` by hand. It is safe to re-run.

## What the script does
- Checks requirements and stops with a list of missing ones plus the `apt`/`cargo` command for each; it never installs system packages or uses `sudo`.
- Requirements: Neovim ≥ 0.12, git, C compiler, curl, tar, unzip, cargo/rustc, node + npm, ripgrep, uv, tree-sitter CLI ≥ 0.26.1 (kitty optional).
- Starts Neovim headless: vim.pack installs every plugin at its lockfile revision.
- Runs `scripts/bootstrap.lua`: treesitter parser update, `:MasonToolsInstallSync` (list in `lua/config/mason_tools.lua`), blink.cmp fuzzy-matcher download, md-render Rust build.
- Checks that kitty's `ctrl+f>[` map points at the installed kitty-scrollback kitten.
- Runs every test suite (`tests/`, `pack-local/*/tests/`) with an isolated cache and checks that headless startup prints nothing.
- Exits non-zero if any step fails.

## Not synced by chezmoi
- `.git/` of this folder, `*.log` files.
- `pack-local/md-render/lib/*.so` — rebuilt by the script (or `:MdRenderBuild`); without it md-render uses its Lua fallback.

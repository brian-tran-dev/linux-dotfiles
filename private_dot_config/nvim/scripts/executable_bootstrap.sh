#!/usr/bin/env bash
# Set up this Neovim config on a new machine (run after `chezmoi apply`).
# Safe to re-run. It never installs system packages: missing requirements are
# listed with the apt/cargo command to install them, then the script stops.
#
#   ~/.config/nvim/scripts/bootstrap.sh
#
# Steps: check requirements -> install plugins (lockfile revisions) ->
# treesitter parsers -> Mason tools -> blink.cmp binary -> md-render and diff-view Rust cores
# -> kitty path check -> tests + headless startup.
set -uo pipefail

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
PACK_DIR="$DATA/site/pack/core/opt"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
ok() { printf '  [ ok ] %s\n' "$*"; }
bad() { printf '  [FAIL] %s\n' "$*"; }
warn() { printf '  [warn] %s\n' "$*"; }

# version_ge "0.12.6" "0.12.0" -> true when $1 >= $2
version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]; }

# ---------------------------------------------------------------------------
bold "1. Requirements"
missing=()   # "what|install command"

need() { # need <command> <description> <install command>
	if command -v "$1" >/dev/null 2>&1; then
		ok "$2 ($(command -v "$1"))"
	else
		bad "$2: not found"
		missing+=("$2|$3")
	fi
}

if command -v nvim >/dev/null 2>&1; then
	nv=$(nvim --version | head -1 | sed -E 's/^NVIM v([0-9.]+).*/\1/')
	if version_ge "$nv" "0.12.0"; then ok "Neovim $nv"; else bad "Neovim $nv (need >= 0.12)"; missing+=("Neovim >= 0.12|apt ships 0.11; build from source (https://github.com/neovim/neovim/blob/master/BUILD.md) or use a release tarball from https://github.com/neovim/neovim/releases"); fi
else
	bad "Neovim: not found"
	missing+=("Neovim >= 0.12|apt ships 0.11; build from source (https://github.com/neovim/neovim/blob/master/BUILD.md) or use a release tarball from https://github.com/neovim/neovim/releases")
fi

need git "git" "sudo apt install git"
need cc "C compiler (treesitter parsers)" "sudo apt install build-essential"
need curl "curl" "sudo apt install curl"
need tar "tar" "sudo apt install tar"
need unzip "unzip (Mason)" "sudo apt install unzip"
need cargo "cargo/rustc (md-render, diff-view, tree-sitter CLI)" "sudo apt install cargo   # or rustup: https://rustup.rs"
need node "node (Mason JS servers/formatters)" "sudo apt install nodejs npm"
need npm "npm (Mason JS servers/formatters)" "sudo apt install npm"
need rg "ripgrep (picker grep)" "sudo apt install ripgrep"
need uv "uv (Python provider venv)" "cargo install --locked uv   # or: curl -LsSf https://astral.sh/uv/install.sh | sh"

if command -v tree-sitter >/dev/null 2>&1; then
	tsv=$(tree-sitter --version | awk '{print $2}')
	if version_ge "$tsv" "0.26.1"; then ok "tree-sitter CLI $tsv"; else bad "tree-sitter CLI $tsv (need >= 0.26.1)"; missing+=("tree-sitter CLI >= 0.26.1|cargo install --locked tree-sitter-cli"); fi
else
	bad "tree-sitter CLI: not found"
	missing+=("tree-sitter CLI >= 0.26.1|cargo install --locked tree-sitter-cli   # not the npm package")
fi

command -v kitty >/dev/null 2>&1 || warn "kitty not found (only needed for kitty-scrollback)"

if [ ${#missing[@]} -gt 0 ]; then
	echo
	bold "Install the missing requirements, then re-run this script:"
	for m in "${missing[@]}"; do
		printf '  - %s\n      %s\n' "${m%%|*}" "${m#*|}"
	done
	echo "  (cargo-installed binaries go to ~/.cargo/bin; make sure it is on PATH)"
	exit 1
fi

# ---------------------------------------------------------------------------
bold "2. Plugins, parsers, Mason, blink.cmp, md-render, diff-view"
# Starting Neovim runs init.lua: vim.pack installs every plugin at its
# nvim-pack-lock.json revision on the first vim.pack call (no prompt here).
cd "$CONFIG" || exit 1
if ! nvim --headless --cmd "let g:pack_confirm = v:false" -c "luafile $CONFIG/scripts/bootstrap.lua"; then
	bad "setup steps failed (see above)"
	exit 1
fi

# ---------------------------------------------------------------------------
bold "3. Kitty scrollback"
kitten_py="$PACK_DIR/kitty-scrollback.nvim/python/kitty_scrollback_nvim.py"
kitty_conf="${XDG_CONFIG_HOME:-$HOME/.config}/kitty/keybindings.conf"
if [ -f "$kitten_py" ]; then
	ok "kitten present: $kitten_py"
	if [ -f "$kitty_conf" ] && ! grep -qF "$kitten_py" "$kitty_conf"; then
		warn "$kitty_conf does not point to $kitten_py — update the ctrl+f>[ map"
	fi
else
	bad "kitty-scrollback kitten missing: $kitten_py"
fi

# ---------------------------------------------------------------------------
bold "4. Tests"
failed=0
tests=("$CONFIG"/tests/*.lua "$CONFIG"/pack-local/md-render/tests/run_all.lua "$CONFIG"/pack-local/diff-view/tests/run_all.lua)
for f in "$CONFIG"/pack-local/*/tests/*.lua; do
	case "$f" in */md-render/* | */diff-view/*) continue ;; esac # these run through their run_all.lua
	tests+=("$f")
done
for t in "${tests[@]}"; do
	name=${t#"$CONFIG/"}
	# Isolated cache so tests never touch the real pack-local caches.
	if XDG_CACHE_HOME=$(mktemp -d) nvim --clean --headless -l "$t" >/dev/null 2>&1; then
		ok "$name"
	else
		bad "$name   (run: nvim --clean --headless -l $t)"
		failed=1
	fi
done

out=$(nvim --headless -c 'qa' 2>&1)
if [ -z "$out" ]; then ok "headless startup clean"; else bad "headless startup printed:"; echo "$out" | sed 's/^/      /'; failed=1; fi

echo
if [ $failed -eq 0 ]; then bold "Done. Open nvim; :checkhealth for details."; else bold "Finished with failures (see above)."; exit 1; fi

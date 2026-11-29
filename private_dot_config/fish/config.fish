# Preserve vi mode without tracking Fish's generated upgrade-migration file.
set --global fish_key_bindings fish_vi_key_bindings

# Install NodeJS
if test -z "$(fisher list nvm)"
	fisher install jorgebucaran/nvm.fish
	nvm install lts
	set --global nvm_default_version lts
end

if test -z "$(nvm list)"
	echo "Run nvm config"
	nvm install lts
	set --global nvm_default_version lts
end

if status is-interactive
	set fish_greeting
	bind -M insert ctrl-tab accept-autosuggestion
	bind -M default ctrl-tab accept-autosuggestion
	bind -M paste ctrl-tab accept-autosuggestion
	bind -M visual ctrl-tab accept-autosuggestion
	bind -M replace ctrl-tab accept-autosuggestion
	bind -M replace_one ctrl-tab accept-autosuggestion
	bind -M insert ctrl-u undo

	set fish_vi_force_cursor 1
	# Emulates vim's cursor shape behavior
	# Set the normal and visual mode cursors to a block
	set fish_cursor_default block blink
	# Set the insert mode cursor to a line
	set fish_cursor_insert line blink
	# Set the replace mode cursors to an underscore
	set fish_cursor_replace_one underscore
	set fish_cursor_replace underscore
	# Set the external cursor to a line. The external cursor appears when a command is started.
	# The cursor shape takes the value of fish_cursor_default when fish_cursor_external is not specified.
	set fish_cursor_external line
	# The following variable can be used to configure cursor shape in
	# visual mode, but due to fish_cursor_default, is redundant here
	set fish_cursor_visual block

	bind -M insert alt-i backward-char forward-char
	bind -M default -m insert alt-i end-of-line repaint-mode
	bind -M replace_one -m default alt-i cancel repaint-mode
	bind -M replace -m default alt-i cancel repaint-mode
	bind -M visual -m default alt-i end-selection repaint-mode
	bind -M insert ctrl-backspace backward-kill-word

	set fzf_fd_opts --unrestricted

	starship init fish | source
	fzf --fish | source
	zoxide init fish | source
	nvm use lts -s
end

source "$HOME/.cargo/env.fish"

# pyenv
set -gx PYENV_ROOT "$HOME/.pyenv"
# set -gxp PATH "$PYENV_ROOT/bin"
fish_add_path -pP "$PYENV_ROOT/bin"
pyenv init - fish | source
# pyenv end

# bun
set -gx BUN_INSTALL "$HOME/.bun"
fish_add_path -pP $BUN_INSTALL/bin
# bun end

# yarn
# yarn set version stable
# yarn end

# pnpm
set -gx PNPM_HOME "$HOME/.local/share/pnpm"
if test "$PATH[1]" != "$PNPM_HOME/bin"
  set -gx PATH "$PNPM_HOME/bin" $PATH
end
# pnpm end

# texlive
set -gxp MANPATH "$HOME/.local/texlive/2025/texmf-dist/doc/man"
set -gxp INFOPATH "$HOME/.local/texlive/2025/texmf-dist/doc/info"
fish_add_path -pP "$HOME/.local/texlive/2025/bin/x86_64-linux"
# texlive end

set -gxp CODEX_AUTH_PER_PROJECT_ACCOUNTS 0
# opencode end


# Added by Antigravity CLI installer
set -gx PATH "/home/tpakhoa/.local/bin" $PATH

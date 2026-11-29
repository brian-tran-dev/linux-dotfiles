function chat
    set -l work_dir (pwd)
    set -l opencode_args $argv

    if test -n "$argv[1]"; and test -d "$argv[1]"
        set work_dir (realpath $argv[1])
        set opencode_args $argv[2..-1]
    end

    set -l runtime_dir "$XDG_RUNTIME_DIR"
    if test -z "$runtime_dir"
        set runtime_dir /run/user/(id -u)
    end
    set -l usage_dir "$runtime_dir/opencode-codex-usage"

    set -l work_mount
    if not contains -- "$work_dir" \
            "$HOME/.config/opencode" \
            "$HOME/.local/share/opencode" \
            "$HOME/.local/state/opencode" \
            "$HOME/.cache/opencode" \
            "$HOME/.gemini" \
            "$HOME/.config/nvim" \
            "$HOME/.local/share/nvim" \
            "$HOME/.local/state/nvim" \
            "$HOME/.cache/nvim" \
            "$usage_dir" \
            "$HOME/.pyenv/versions/3.13.11"
        # Do not remount a read-only directory's descendants as writable.
        if not string match --quiet -- "$HOME/.config/nvim/*" "$work_dir"; and not string match --quiet -- "$HOME/.pyenv/versions/3.13.11/*" "$work_dir"; and not string match --quiet -- "$usage_dir/*" "$work_dir"; and not string match --quiet -- "$HOME/.gemini/*" "$work_dir"
            set work_mount --mount "type=bind,src=$work_dir,dst=$work_dir"
        end
    end

    set -l image localhost/opencode-dev:brian-personal
    if not podman image exists $image
        echo "Build the development image with Neovim first:" >&2
        echo 'make -C "$HOME/Project/me/dki-docker-images/oci-opencode" build-cache' >&2
        return 1
    end

    set -l notify_dir "$runtime_dir/opencode-notify"
    set -l context_args
    if command -q systemctl
        systemctl --user start opencode-codex-usage.service
    end
    if test -d "$usage_dir"
        set -a context_args \
            --mount "type=bind,src=$usage_dir,dst=$usage_dir,ro" \
            --env "OPENCODE_CODEX_USAGE_FILE=$usage_dir/status.json" \
            --env "OPENCODE_CODEX_USAGE_SOCKET=$usage_dir/usage.sock"
    else
        echo "Warning: shared Codex usage cache is unavailable." >&2
    end
    if command -q systemctl
        systemctl --user start opencode-notify.service
    end
    if test -S "$notify_dir/notify.sock"
        set -a context_args \
            --mount "type=bind,src=$notify_dir,dst=$notify_dir,ro" \
            --env "OPENCODE_NOTIFY_SOCKET=$notify_dir/notify.sock"
        if test "$HERDR_ENV" = 1; and test -n "$HERDR_PANE_ID"; and test -S "$HERDR_SOCKET_PATH"
            # The proxy permits only this pane's OpenCode lifecycle/session
            # reports, and reconnects to Herdr after a server restart.
            set -l proxy (python3 "$HOME/.config/opencode/helpers/notify.py" \
                --register-herdr "$HERDR_SOCKET_PATH" --pane "$HERDR_PANE_ID")
            if test $status -ne 0
                echo "Unable to create the scoped Herdr bridge." >&2
                return 1
            end
            set -a context_args --env HERDR_ENV=1 \
                --env "HERDR_SOCKET_PATH=$proxy" \
                --env "HERDR_PANE_ID=$HERDR_PANE_ID"
            for variable in HERDR_WORKSPACE_ID HERDR_TAB_ID
                if set -q $variable
                    set -a context_args --env "$variable=$$variable"
                end
            end
        end
    else
        echo "Warning: desktop notification bridge is unavailable." >&2
    end

    # Import only the host-side X11 credentials; never pass them to Podman.
    set -l clipboard_dir "$runtime_dir/opencode-clipboard"
    if command -q systemctl
        set -l display_vars
        for variable in DISPLAY XAUTHORITY
            if set -q $variable; and test -n "$$variable"
                set -a display_vars $variable
            end
        end
        if test (count $display_vars) -gt 0
            systemctl --user import-environment $display_vars
        end
        if not systemctl --user start opencode-clipboard.service
            echo "Unable to start the host clipboard bridge." >&2
            return 1
        end
    end
    if not test -S "$clipboard_dir/clipboard.sock"
        echo "Clipboard bridge unavailable; reload/start opencode-clipboard.service." >&2
        return 1
    end
    set -a context_args \
        --mount "type=bind,src=$clipboard_dir,dst=$clipboard_dir,ro" \
        --env "OPENCODE_CLIPBOARD_SOCKET=$clipboard_dir/clipboard.sock"

    # Container-only OAuth/config/history; never expose the desktop keyring or
    # assume the host's ~/.gemini files contain its keyring-backed credentials.
    set -l agy_dir "$HOME/.local/share/opencode-agy"
    if not mkdir -p -m 700 -- "$agy_dir"
        return 1
    end

    # The engine writes the authoritative ID before the entrypoint starts.
    # Mount only this private directory, never the Podman/Docker control socket.
    set -l container_dir (mktemp -d "$runtime_dir/opencode-container.XXXXXXXX")
    if test $status -ne 0
        return 1
    end

    HERDR_AGENT=opencode podman run \
        --rm --interactive --tty \
        --cidfile "$container_dir/id" \
        --env TERM=xterm-256color \
        --env "HOME=$HOME" \
        --env EDITOR=nvim \
        --env VISUAL=nvim \
        --env OPENCODE_CONTAINER_ENGINE=podman \
        --env OPENCODE_CONTAINER_ID_FILE=/run/opencode-container/id \
        --network host \
        --mount "type=bind,src=$container_dir,dst=/run/opencode-container,ro" \
        --mount "type=bind,src=$agy_dir,dst=$HOME/.gemini" \
        --mount type=bind,src="$HOME/.config/opencode",dst="$HOME/.config/opencode" \
        --mount type=bind,src="$HOME/.local/share/opencode",dst="$HOME/.local/share/opencode" \
        --mount type=bind,src="$HOME/.local/state/opencode",dst="$HOME/.local/state/opencode" \
        --mount type=bind,src="$HOME/.cache/opencode",dst="$HOME/.cache/opencode" \
        --mount type=bind,src="$HOME/.config/nvim",dst="$HOME/.config/nvim",ro \
        --mount type=bind,src="$HOME/.local/share/nvim",dst="$HOME/.local/share/nvim" \
        --mount type=bind,src="$HOME/.local/state/nvim",dst="$HOME/.local/state/nvim" \
        --mount type=bind,src="$HOME/.cache/nvim",dst="$HOME/.cache/nvim" \
        --mount type=bind,src="$HOME/.pyenv/versions/3.13.11",dst="$HOME/.pyenv/versions/3.13.11",ro \
        --mount type=bind,src="$HOME/.ssh/config_container",dst="$HOME/.ssh/config",ro \
        --mount type=bind,src="$HOME/.ssh/github_ed25519",dst="$HOME/.ssh/github_ed25519",ro \
        --mount type=bind,src="$HOME/.ssh/aws_codecommit_rsa",dst="$HOME/.ssh/aws_codecommit_rsa",ro \
        --mount type=bind,src="$HOME/.ssh/known_hosts",dst="$HOME/.ssh/known_hosts",ro \
        $work_mount \
        $context_args \
        --workdir "$work_dir" \
        --cpus=2 \
        $image $opencode_args
    set -l run_status $status
    # --rm normally removes the cidfile. Also handle failed container starts.
    if test -f "$container_dir/id"
        rm -- "$container_dir/id"
    end
    rmdir -- "$container_dir"
    return $run_status
end

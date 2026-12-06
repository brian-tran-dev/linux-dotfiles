# Update check

## Behavior
- Runs only when the user presses `c`; nothing is fetched automatically. `c` is ignored while a check runs and works again as soon as it finishes (whatever the outcome).
- For each plugin, at most 8 at a time (`check.limits.parallel`): `git fetch --quiet --tags --force origin`, then resolve the revision vim.pack would move to.
- Counts commits between the plugin's revision and that target (`git rev-list --count`); from `HEAD` when vim.pack has no recorded revision.
- While running, the header shows "checking for updates… N/M" (plugins finished / total); rows update when all plugins finish.

## Target revision
- No version: the remote default branch (`origin/HEAD`).
- Branch name: `origin/<branch>`.
- Tag or commit: pinned, so the target is the same revision (0 behind).
- Semver range (`vim.version.range`): the greatest tag inside the range.

## Results
- `↑ N new commits` when behind, `up to date` when not, `check failed: <reason>` when the fetch, the resolution or the count fails or times out; the header adds `· N failed`.
- Each result stores the revision it was computed for (`rev`). Once the plugin's revision differs (after `u`, `U` or `L`) the count is stale and not shown: `up to date` when the plugin is now at the check's target, otherwise `needs re-check`. Results cached before `rev` was stored also show `needs re-check`.
- The last result is cached in `~/.cache/nvim/pack-local/pack-ui/last_check.json` (1 MB cap) so the panel shows it on next open.
- Applying updates is a separate step (`u` / `U`).

## Timeouts and prompts
- Every git call has a time limit (`check.limits`): 60 s for `git fetch`, 10 s for local commands.
- git runs without a controlling terminal (own session and process group, `vim.system{ detach = true }`) and with `GIT_TERMINAL_PROMPT=0`, so it fails instead of asking for a username or password.
- ssh gets `GIT_SSH_COMMAND="ssh -oBatchMode=yes"` (no password or host-key questions), unless the user set `GIT_SSH_COMMAND`, `GIT_SSH` or `core.sshCommand` (read per plugin with `git config --get core.sshCommand`), which would be overridden by it; those setups are left alone.
- On timeout the plugin is marked `timed out after 60 s` at once and its process group (git plus ssh or remote helpers) gets SIGTERM, so git can remove its lock files; SIGKILL follows 2 s later if anything is still running.
- The timeout is enforced by pack-ui itself: `vim.system` reports an exit only after every pipe is closed, and a hung child (e.g. ssh) keeps git's pipes open even after git is killed.
- git processes still running when Neovim exits get SIGTERM (`VimLeavePre`).

## Error handling
- Every step of a plugin's chain runs protected: a Lua error in any callback, or a malformed `vim.pack.get()` entry, becomes `check failed: internal error: …` for that plugin. The run always finishes.
- The reason is git's `fatal:`/`error:` line (else the first line), with control characters stripped because it can contain text sent by the remote; at most 200 characters are stored and 60 shown.

## Safety
- All git calls use argument lists through `vim.system` (no shell) and run asynchronously.
- Network access happens only here, by explicit user action.

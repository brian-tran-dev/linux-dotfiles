# Update check

## Behavior
- Runs only when the user presses `c`; nothing is fetched automatically.
- For each plugin, in parallel: `git fetch --quiet --tags --force origin`, then resolve the revision vim.pack would move to.
- Counts commits between the current revision and that target (`git rev-list --count`).
- While running, the header shows "checking for updates…"; rows update when all plugins finish.

## Target revision
- No version: the remote default branch (`origin/HEAD`).
- Branch name: `origin/<branch>`.
- Tag or commit: pinned, so the target is the same revision (0 behind).
- Semver range (`vim.version.range`): the greatest tag inside the range.

## Results
- `↑ N new commits` when behind, `up to date` when not, `check failed` when fetch or resolution fails.
- The last result is cached in `~/.cache/nvim/pack-local/pack-ui/last_check.json` (1 MB cap) so the panel shows it on next open.
- Applying updates is a separate step (`u` / `U`).

## Safety
- All git calls use argument lists through `vim.system` (no shell) and run asynchronously.
- Network access happens only here, by explicit user action.

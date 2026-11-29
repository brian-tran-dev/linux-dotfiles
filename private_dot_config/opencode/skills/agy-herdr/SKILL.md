---
name: Antigravity workers via Herdr
description: Delegate tasks to interactive Antigravity (agy) workers using the private container-local Herdr server; inspect progress, answer scoped questions, and stop workers.
---

# Antigravity workers via Herdr

OpenCode is the orchestrator, outside the worker server's panes. The container
entrypoint starts a private headless Herdr server; each worker gets its own pane.

## Boundary and model

- Use **`agy-herdr`**, not raw `herdr`, for every worker operation. The wrapper
  selects the local socket and clears inherited host pane/session identifiers.
- Do not overwrite global `HERDR_*` variables: OpenCode's notification integration
  still uses those to report to the outer host pane through a report-only proxy.
- Do not require `HERDR_ENV=1` or use `--current`: OpenCode is not a pane in the
  local worker server. Use explicit worker names and returned pane IDs.
- If `agy-herdr` is missing or its server is unavailable, report that limitation.
  Never fall back to controlling the host Herdr or download/install tools yourself.
- All workers must use **`gemini-3.8-flash-medium`** (Gemini 3.8 Flash, Medium).
  `agy-herdr start` validates `agy models` and pins `--model` explicitly. Do not
  silently switch model, reasoning level, account, or billing provider.
- Workers share the container's mounted files and credentials. They are not
  isolated from OpenCode or from one another.

## Start and delegate

```sh
agy-herdr status server --json
agy-herdr start reviewer --cwd "$PWD" --plan
agy-herdr agent prompt reviewer "Review the current task without changing files. Summarize concrete findings." --wait --timeout 120000
agy-herdr agent read reviewer --source recent-unwrapped --lines 120
```

Omit `--plan` only when the delegated task authorizes edits. Start allocates a
dedicated workspace/root pane without stealing focus, then launches `agy` there.
Do not create an extra split just to obtain the first pane.

Keep assignments bounded: provide the goal, allowed files, constraints, and what
to return. Do not submit a second prompt while an earlier one is still working.
For concurrent edits, use separate Git worktrees only when the repository
metadata and checkout paths are mounted; otherwise serialize changes to avoid
collisions. Review worker changes and run the relevant tests before accepting them.

The start response identifies the worker. If startup is blocked, it prints the
pane ID and retains the worker name for inspection. Do not blindly retry start.

## Wait, read, and answer

```sh
agy-herdr agent get reviewer
agy-herdr agent wait reviewer --until idle --until done --until blocked --timeout 120000
agy-herdr agent read reviewer --source visible
```

- `idle`/`done`: ready for input. Read the actual result; status alone is not proof
  the task succeeded.
- `working`: wait; avoid unrelated prompts that could confuse turn completion.
- `blocked`: read `--source visible` **before** sending any keys. Resolve only the
  exact visible question/approval within the user's delegated scope.
- `unknown`: inspect; never interpret this as successful completion.
- A timeout or `agent_prompt_stalled` does not mean input was not delivered.
  Read the worker before retrying to avoid duplicate actions.

For a visible, routine multiple-choice question, choose the appropriate option:

```sh
agy-herdr agent send-keys reviewer down enter
agy-herdr agent wait reviewer --until idle --until done --until blocked --timeout 120000
agy-herdr agent read reviewer --source visible
```

Use the keys shown by that dialog; navigation differs by screen. Re-read after
each decision. Do not send blind `y`, select "always allow", disable permissions,
or use `--dangerously-skip-permissions`. Ask the user about destructive actions,
new dependencies, external publication, secrets, authentication, or decisions
outside the delegated scope. Never enter credentials or OAuth codes yourself.

If a full response cannot be read from scrollback, ask the worker to write a
summary into a narrowly scoped temporary file, then read that file directly.

## Authentication

Credentials/configuration persist in the container's `~/.gemini`, backed by the
host's dedicated `~/.local/share/opencode-agy` directory. Host keyring sign-in is
not automatically available inside the container. If authentication is needed,
ask the user to run this **on the host** in an interactive terminal:

```sh
podman exec -it <container-id> agy
# Or: docker exec -it <container-id> agy
```

The user completes the browser/manual sign-in. Then verify `agy models` inside
the container and retry start. Do not copy tokens from the host keyring or
introduce an API key unless explicitly requested.

## Stop

```sh
agy-herdr stop reviewer
```

This verifies the recorded terminal identity, terminates its process, and closes
only that worker's dedicated pane. Do not close the host pane or stop the entire
server to clean up one worker. Stopping the OpenCode container stops all its
workers; conversations/authentication persist, but worker processes do not.

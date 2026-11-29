# Shared Codex usage

Codex Usage appears at the top of the sidebar, before the built-in sections
(including Context and Todo), and shows the last successful fetch time in
`Asia/Ho_Chi_Minh`:

```text
Codex Usage (14:32:10)
5h 82% · 7d 41%
```

Weekly-only limits and exhausted `0%` remain visible. A native spinner appears
during quota retrieval. The same compact usage/spinner appears right-aligned in
the supported prompt-footer row, below the agent/model metadata, immediately
before the built-in context usage and command hint (for example,
`5h 82% · 7d 41%  87.0K (8%)  ctrl+p commands`). Only this
footer contribution hides below 70 terminal columns; built-in content and
sidebar preferences are unchanged. Ctrl+S still toggles the sidebar.

## Host setup

Install Codex CLI on the host; nothing is needed in the container image.

```sh
systemctl --user daemon-reload
systemctl --user enable --now opencode-codex-usage.service
python3 ~/.config/opencode/helpers/codex_usage.py login
```

The last command opens a one-time browser login. Add `--device-auth` for a
device-code login if enabled for your ChatGPT account. It uses the separate
`~/.local/share/opencode-codex` home, leaving normal `~/.codex` and OpenCode
logins unchanged. Codex owns OAuth storage and renewal. Do not copy the normal
Codex auth file into this home: rotating refresh tokens need a single owner.

The old fixed timer is replaced by one continuously running user service.
There is one shared schedule for all applications and containers:

- Startup performs one fetch, then refreshes **hourly** by default.
- Activation in hourly mode fetches immediately and enables **two-minute**
  refreshes for **15 minutes**.
- Activation while fast only extends expiry to 15 minutes from that activation.
  It neither fetches immediately nor resets the two-minute cadence.
- Expiry returns to an hourly deadline measured from the last attempt.
- Fetches are serialized. An activation during an existing fetch uses that
  fetch instead of starting another one.
- Failed quota retrievals retry after **150 ms**, **300 ms**, and **550 ms**
  (up to four attempts total), within one shared **30-second** timeout. The spinner
  stays active throughout; only exhausted retries or timeout mark usage
  unavailable. Missing login or CLI setup still fails immediately.

The collector invokes only Codex app-server initialization and
`account/rateLimits/read`: no inference or conversations. Scheduling uses a
monotonic clock. Snapshots record UTC ISO-8601 timestamps ending in `Z`;
`fetchedAt` changes only after success. Failures retain last-success time but
display `Codex unavailable`, not stale percentages.

## Activation and status

The automatically discovered server companion observes each successful LLM
response separately, including main-agent tool-call responses and managed
subagent responses. It uses V2 session HTTP and experimental WebSocket hooks,
without changing provider, payload bytes, frames, or selected transport.
Activation is asynchronous and collector failures never block inference.
Tokens, headers, tool results, agent-turn completion, failed streams, and
cancelled streams do not activate it. Response IDs are bounded/deduplicated.
Headerless HTTP responses are also inspected for valid protocol completion
envelopes: native subscription responses do not always expose `Content-Type`.

Other host applications can activate the same service:

```sh
python3 ~/.config/opencode/helpers/codex_usage.py activate
python3 ~/.config/opencode/helpers/codex_usage.py status
systemctl --user status opencode-codex-usage.service
```

For trigger diagnostics, query the companion on the OpenCode server handling
the session (supply `--server` when using an explicit server):

```sh
opencode api post /api/rpc/local.codex-usage/status \
  --header "x-opencode-directory:$PWD" --data '{"input":{}}'
```

This passively returns load time, transport/completion counts, and activation
success/failure counts. It contains no payloads or credentials and does not
activate fast mode. Counters reset when the plugin reloads.

The private socket is `$XDG_RUNTIME_DIR/opencode-codex-usage/usage.sock`.
Its newline-delimited JSON protocol accepts exactly one action per connection:

```json
{"action":"activate"}
```

`status` returns one snapshot; `watch` returns the initial snapshot and pushes
updates until disconnect. Neither activates fast mode. The TUI uses `watch`,
reconnects after service restarts, and never fetches quota itself. The
`/codex-usage` command only re-evaluates received state locally.

Only the same host UID is accepted. There is no TCP listener or remote access.
The runtime directory is mode 0700; socket and atomically replaced
`status.json` are mode 0600. Snapshots contain only usage, availability, refresh
state, schedule, and timestamps. No prompts, response text, tokens, or account
details are sent to the collector or saved in snapshots.

`chat.fish` starts the service and mounts this runtime directory **read-only**.
Unix-socket connections work through a read-only bind mount. The credential
home is never mounted. Start a new `chat` container to pick up the socket
environment variable/mount; no Dockerfile changes are needed.

Restart/reopen OpenCode to load the new server companion and TUI plugin. With
a shared background server, reload the location's plugins or restart that
server when convenient; existing sessions need not be deleted.

For installations outside PATH, the host helper discovers Codex under
`~/.local/share/nvm/v*/bin` and `~/.nvm/versions/node/v*/bin`. Host overrides:
`OPENCODE_CODEX_BIN` and `OPENCODE_CODEX_HOME` (otherwise respects
`XDG_DATA_HOME`). Configure matching systemd overrides for login and service
consistency. Clients can override `OPENCODE_CODEX_USAGE_SOCKET`.

## Tests

```sh
PYTHONDONTWRITEBYTECODE=1 python3 ~/.config/opencode/tests/test_codex_usage.py
bun test ~/.config/opencode/plugins/codex-usage
```

Optional installed-OpenCode integration checks use isolated data and local fake
endpoints, without login or paid inference:

```sh
PYTHONDONTWRITEBYTECODE=1 python3 ~/.config/opencode/tests/test_codex_usage_tui.py
bun ~/.config/opencode/tests/codex_usage_integration.ts
```

These check sidebar/footer rendering, footer ordering before context/commands,
the 69/70-column boundary, spinner, time zone, resizing, disconnects,
automatic companion discovery, and one HTTP/WebSocket activation per completed
parent or subagent response, including interim responses while the child runs.

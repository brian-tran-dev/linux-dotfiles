# Container sidebar identity

Prepends one line above Codex Usage in the sidebar:

```text
Container P c8d0ef879313
```

`P` means Podman; `D` means Docker. The ID is shortened to 12 characters. The
sidebar preference is unchanged (Ctrl+S toggles it). No footer is added, and no
line is shown when the terminal client runs on the host.

This CLI-only plugin detects identity once when it loads. `chat.fish` runs the
terminal client and standalone server in the same container, so no server
companion, RPC, polling, or engine socket is needed. A host terminal client
connected to a remote container server intentionally does not show that server's
identity.

## ID sources

`chat.fish` mounts a private cidfile directory read-only and sets:

- `OPENCODE_CONTAINER_ENGINE=podman` (or `docker` in another launcher).
- `OPENCODE_CONTAINER_ID_FILE=/run/opencode-container/id`.

An explicit `OPENCODE_CONTAINER_ID` is also supported. Valid injected engine/ID
metadata is checked first and skips native detection. Without it, the plugin
checks Podman's `/run/.containerenv`, Docker's `/.dockerenv`, and
recognized cgroup/hostname-mount paths. It does not query an engine socket, run
engine commands, or mistake a custom hostname for a container ID. If a supported
runtime is detected but all ID sources are hidden, it shows `Container P unknown`
or `Container D unknown`; supply the cidfile metadata for reliable identification.

Docker launchers can use `docker run --cidfile <host-directory>/id` with a
read-only bind mount of that directory, just like Podman. No privileged flags,
host cgroup namespace, or Docker/Podman control socket are needed.

## Tests

```sh
bun test ~/.config/opencode/plugins/container-info
```

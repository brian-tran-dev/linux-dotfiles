# Util

## Sanitize
- `require("pack_local.util").sanitize(s)` removes CSI and OSC terminal escape sequences.
- Removes all other control characters except tab and newline (callers split or replace newlines for single-line display).
- Used on git output, LSP replies and any other untrusted text before it is displayed.
- Text without any control character is returned unchanged without running the substitutions.

## Debounce
- `debounce(ms, fn)` returns `call, cancel, close`.
- `call(...)` restarts a timer; `fn` runs once, `ms` after the last call, on the main loop with the last arguments.
- `cancel()` stops a pending call.
- `close()` stops and closes the timer; later calls do nothing. Owners must call it when they go away (for example when a plugin detaches from a buffer): libuv keeps an open timer, and everything its callback captures, alive until it is closed.

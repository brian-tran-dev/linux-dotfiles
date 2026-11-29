# Util

## Sanitize
- `require("pack_local.util").sanitize(s)` removes CSI and OSC terminal escape sequences.
- Removes all other control characters except tab and newline (callers split or replace newlines for single-line display).
- Used on git output, LSP replies and any other untrusted text before it is displayed.

## Debounce
- `debounce(ms, fn)` returns `call, cancel`.
- `call(...)` restarts a timer; `fn` runs once, `ms` after the last call, on the main loop with the last arguments.
- `cancel()` stops a pending call.

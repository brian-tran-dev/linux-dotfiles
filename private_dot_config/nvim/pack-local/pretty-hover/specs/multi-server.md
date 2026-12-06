# Multi-server hover

## Behavior
- `require("pretty_hover").hover()` sends `textDocument/hover` to every client attached to the current buffer that supports hover.
- Each client gets position params in its own offset encoding.
- The float opens when every client has answered, or `deadline_ms` (300 ms) after the first non-empty answer, whichever comes first.
- At that point requests still open are cancelled with `client:cancel_request()` (`$/cancelRequest`); answers arriving later are ignored.
- Errors and empty answers (no visible text) count as answers but do not start the deadline and are left out of the merge.
- If no client gives a non-empty answer, the hover waits until all have answered (a server that never answers then blocks it until the request is cancelled).
- Results are merged ordered by client id. With more than one answering client, each section starts with `# <client name>`; sections are separated by `---`.
- `plaintext` results are shown as plain text when there is a single client, or wrapped in a code fence when merged.
- Other results go through `vim.lsp.util.convert_input_to_markdown_lines`, then the doc-tag converter.
- A result that converts to nothing visible (e.g. only an empty code fence) counts as no information.

## Cancelling and stale answers
- At most one hover request is in flight; starting a new hover cancels the previous one, so an older answer is never shown.
- `CursorMoved`, `InsertEnter`, `TextChanged`, `BufLeave` or `WinLeave` in the source buffer cancels the request.
- A `CursorMoved`/`TextChanged` that arrives late for a move or change made before the request does not cancel it.
- Before showing, the current window, its buffer, the cursor position and `b:changedtick` must still be what they were at request time; otherwise the answer is dropped without a message.
- The answer is also dropped while a command line, a prompt or an operator is pending (the float would take focus).
- `require("pretty_hover").cancel()` cancels the request in flight; `.close()` cancels it and closes the float.

## Hovered range
- When a result includes `range`, that range is highlighted with `LspReferenceTarget` in the source buffer.
- The highlight is set only once the float is open, and cleared when the float closes; when no float opens (no information, number formats) none is set.

## Fallbacks
- No hover-capable client: show number formats for the word under the cursor, otherwise warn.
- All clients returned nothing or errors: show number formats, otherwise notify "No information available".
- Server errors are written to the LSP log only.

## Options
- `multi_server = true` — set to `false` to only ask the first client.
- `deadline_ms = 300` — how long to wait for the other clients after the first non-empty answer; `false` waits for every client.

## Security
- All server text is sanitized (terminal escape sequences and control characters removed) before display.
- No network access, no files written.

# Multi-server hover

## Behavior
- `require("pretty_hover").hover()` sends `textDocument/hover` to every client attached to the current buffer that supports hover.
- Each client gets position params in its own offset encoding.
- Waits for all clients, then merges results ordered by client id.
- With more than one answering client, each section starts with `# <client name>`; sections are separated by `---`.
- `plaintext` results are shown as plain text when there is a single client, or wrapped in a code fence when merged.
- Other results go through `vim.lsp.util.convert_input_to_markdown_lines`, then the doc-tag converter.
- If the user switched buffers before all answers arrived, the result is ignored.

## Hovered range
- When a result includes `range`, that range is highlighted with `LspReferenceTarget` in the source buffer.
- The highlight is cleared when the float closes.

## Fallbacks
- No hover-capable client: show number formats for the word under the cursor, otherwise warn.
- All clients returned nothing or errors: show number formats, otherwise notify "No information available".
- Server errors are written to the LSP log only.

## Options
- `multi_server = true` — set to `false` to only ask the first client.

## Security
- All server text is sanitized (terminal escape sequences and control characters removed) before display.
- No network access, no files written.

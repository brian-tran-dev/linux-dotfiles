# Diff engine

## What it computes
- For one file: the changed blocks (old start/count, new start/count), which old and new lines pair up inside each changed block, and the changed byte ranges inside each paired line (word level, refined to characters).
- Used by the single view, the multi view, the folder summary counts for unsaved buffers, and conflicts (ours/theirs panes).

## Documents
- A document holds one side of a file: its bytes in one contiguous buffer, the start offset of each line (4 bytes per line) and a 64-bit hash per line (8 bytes per line). Lines are never copied individually.
- The old side of a file is loaded once and reused for every re-diff.
- The editable side is updated incrementally: changed line ranges reported by `nvim_buf_attach` `on_lines` are merged between re-diffs, and only those lines are fetched, spliced in and rehashed. If more than half the document changed, it is reloaded whole.
- The hash is a small built-in multiply-mix hash over 8 bytes at a time, seeded randomly per Neovim process, so crafted file contents cannot force collisions; equal hashes are always confirmed by comparing bytes.

## Line diff
1. Trim: two pointers skip the identical lines at the start and at the end (comparing hashes, then bytes). A typical edit leaves only a few lines for the remaining steps.
2. Intern: each remaining line gets a dense integer id from an open-addressing hash table (power-of-two size, linear probing).
3. Filter: lines whose id does not occur on the other side are set aside (they cannot match) and mapped back at the end.
4. Core — histogram diff (git's algorithm, readable results): count occurrences of each id in the old range with a flat array indexed by id (cleared by revisiting the range, not by resetting the whole array), anchor on the rarest line present on both sides, extend the match around it, then repeat on the sub-ranges before and after it. Uses an explicit work stack, never recursion, so huge files cannot overflow the stack.
5. Fallback core — Myers with linear memory (middle-snake divide and conquer, O((N+M)·D) time, O(N+M) memory) for ranges with no usable anchor (every candidate occurs more than 64 times).
6. Cost cap: if a range would need more than `max_cost` steps (default 4,096), the rest of that range is reported as one changed block. The result is always a valid diff, just coarser.
7. Slide: blocks that could be placed at several positions are slid to the position preferred by git's indent heuristic (block boundaries at blank lines and at lower indentation).

## Following a line
- `follow_line(old_lines, new_lines, lnum)`: where line `lnum` of the old text is in the new one, from one line diff (Rust, or the Lua fallback). Used when a hidden session is restored, and when hiding lands on the file shown ([sessions.md](sessions.md)).
- Before the first changed block: the same line. After a block: shifted by the lines it added minus those it removed. Inside a changed block: the new line it pairs with (the line edited in place), else the line at the same place in the block's new lines; a block that only deleted lines gives the line after them. Clamped to the new text; an empty old text gives line 1.
- Runs once per restore or hide, O(diff) plus a walk over the blocks; nothing is kept.

## Line pairing inside a changed block
- Similarity of an old and a new line: both lines' token ids are sorted, the shared count is found with two pointers (O(a+b)), score = 2·shared / (a+b).
- Blocks up to 64×64 lines: dynamic programming over the block picks the in-order pairing with the highest total score; pairs below 0.4 are not paired.
- Larger blocks: the same scoring in a band around the diagonal (±8 lines), O((N+M)·band).
- Unpaired old lines are pure deletions; unpaired new lines are pure additions.

## Word and character highlights
- Tokens: runs of word bytes (letters, digits, `_`, and any non-ASCII UTF-8 byte), runs of whitespace, and single punctuation bytes. Tokens are byte ranges, not copies.
- Each paired line is diffed on token ids with the same trim + Myers steps.
- Noise cleanup: two changed ranges separated by an unchanged run shorter than 3 bytes are merged, so highlights do not break into confetti.
- Character refine: when a changed range is a single token on each side, the common prefix and suffix bytes are trimmed with two pointers (respecting UTF-8 boundaries), so `count1` → `count2` highlights only the digit.
- Blocks with more than 1,000 lines on either side (`word_diff_max_lines`) get line highlights only.

## Memory
- Per open file: its bytes plus 12 bytes per line per side, plus the result records.
- Scratch memory (hash tables, Myers vectors, token arrays) is one per-thread arena reused across calls, so steady-state re-diffs allocate nothing; it shrinks back if it grew to more than 4× the last request.
- Documents and results are freed when the file leaves the in-memory cache, on `:diffToggle` hide and on `:dend`.

## FFI protocol
- `dv_abi_version()` must equal the Lua side's ABI or the library is ignored.
- Documents: `dv_doc_new()`, `dv_doc_set(doc, bytes, len)`, `dv_doc_splice(doc, first_line, old_count, bytes, len)`, `dv_doc_free(doc)`.
- `dv_diff(old_doc, new_doc, opts)` computes the result into a buffer owned by `new_doc` and returns the record count (negative on invalid arguments); `dv_result(new_doc)` returns a pointer to it, valid until the next diff on that document.
- Records are 5 × `int32`: `HUNK old_start old_count new_start new_count`, `PAIR old_line new_line`, `OLD_RANGE line byte_start byte_end`, `NEW_RANGE line byte_start byte_end`.
- Lua reads records in place through the pointer; it builds only a sorted array of block starts for navigation and scroll mapping.
- `unsafe` is limited to turning validated pointers and lengths into slices; everything else is safe, bounds-checked Rust. Zero dependencies, no I/O.

## Lua fallback
- Used when the library is missing or fails to load (`:DiffViewInfo` shows which backend is active).
- Line diff: Neovim's built-in `vim.diff` (xdiff, C) with `algorithm = "histogram"`, `indent_heuristic = true`; line pairing inside blocks uses the same similarity scoring as the Rust engine, so both backends pair lines the same way.
- Word diff: the same tokenizer in Lua, then `vim.diff` over one token per line.
- No incremental documents: each re-diff passes the whole buffer text.

# Branch index (`:diffLog`)

## Goal
- For each commit in the file's history, list the local and remote branches that contain it: first the branch whose tip was updated longest ago, then the rest newest-updated first.
- Avoids one `git branch --contains` process and history walk per commit.

## Inputs
- Branch tips and their last-update time: one `git for-each-ref --format=<oid>%00<committer unix time>%00<short name>` over `refs/heads` and `refs/remotes`, excluding symbolic refs such as `origin/HEAD`.
- History graph: one streaming `git rev-list --topo-order --parents --stdin` process, with the branch tips written to its stdin (no argv length limit). Topological order guarantees every commit comes after all of its children.
- Targets: the commit hashes from the file's history ([diff-log.md](diff-log.md)).

## Algorithm
- Branches are sorted once by last-update time, newest first, and branch i gets bit i. Reading a commit's set bits from lowest to highest then gives newest to oldest, and the oldest-updated branch is the highest set bit, so no commit ever needs its own sort.
- Each branch tip starts with its own bit set.
- Streaming propagation: for each commit as it arrives, its bitset is OR-ed into each parent's bitset (created on first touch).
- A commit's bitset is final when the commit arrives (all children came before it). If it is a target, the result is kept; otherwise its bitset is freed right after propagating.
- As soon as every target has arrived, the process is stopped; older history is never read.
- Commit ids are parsed from hex (SHA-1 and SHA-256) into binary and kept in an open-addressing table that only holds commits currently waiting to arrive.

## Memory and speed
- Memory: the number of commits waiting at once (the width of the history graph) × ⌈branches / 64⌉ 64-bit words, plus one bitset per target. Bitsets live in a slab with a free list, so freed slots are reused instead of reallocated.
- Time: one pass over the history up to the oldest target, O(commits × ⌈branches / 64⌉) word operations.

## Output
- Per target: branch indices in display order (highest set bit first, then the remaining bits from lowest up), mapped to names in Lua.
- A commit with no bits set shows `(no branch)`.

## FFI
- `dv_bi_new(tip_hex, count)`, `dv_bi_targets(index, hex, count)`, `dv_bi_feed(index, bytes, len)` (returns 1 when every target has arrived), `dv_bi_result(index, target, out, cap)`, `dv_bi_free(index)`.

## Lua fallback
- When the library is unavailable: for the commits currently visible in the history list only, run `git for-each-ref --contains <hash>` asynchronously per commit and apply the same ordering; results are kept in memory for the session.

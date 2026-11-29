# Rules

Rules every plugin under `pack-local/` must follow.

- [privacy-security.md](privacy-security.md) — no network/telemetry, bounded caches only, no growing logs, safe process spawning, untrusted-content handling, Rust safety and build hygiene.
- [performance-rust.md](performance-rust.md) — viewport-only rendering, debouncing, caching, async processes, when and how to use Rust with a Lua fallback.
- [structure.md](structure.md) — folder layout, feature spec format, loader convention, index files.

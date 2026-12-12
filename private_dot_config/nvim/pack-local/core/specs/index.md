# core — feature specs

Shared helpers used by the other pack-local plugins.

- [cache.md](cache.md) — bounded, LRU-evicted on-disk cache and `:PackLocalCacheClear`.
- [util.md](util.md) — text sanitizing for untrusted content and a debounce helper.
- [kitty.md](kitty.md) — Kitty graphics transport: detection, temp-file / inline images, Unicode placeholders, cell size (diff-view connectors, scrollbar).

Tests: `nvim --clean --headless -l pack-local/core/tests/test_core.lua` (uses a temporary cache folder) and `pack-local/core/tests/test_kitty.lua`.

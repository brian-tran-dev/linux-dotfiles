# Cache

## Behavior
- `require("pack_local.cache").read(plugin, key)` returns cached string data or `nil`.
- `write(plugin, key, data, cap?)` stores data atomically (write temp file, then rename).
- Reading an entry refreshes its mtime so it counts as recently used.
- After each write the plugin's folder is trimmed to its cap (default 20 MB), oldest entries first.
- `clear(plugin?)` deletes one plugin's cache folder, or all pack-local caches.

## Storage
- Location: `stdpath("cache")/pack-local/<plugin>/` (usually `~/.cache/nvim/pack-local/<plugin>/`).
- Folders are created with mode `0700`, files with `0600`.
- Keys that are not filename-safe (or longer than 120 chars) are stored under their SHA-256.

## Commands
- `:PackLocalCacheClear` — clear every pack-local cache.
- `:PackLocalCacheClear <plugin>` — clear one plugin's cache (completes existing plugin folders).

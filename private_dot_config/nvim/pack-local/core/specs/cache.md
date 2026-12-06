# Cache

## Behavior
- `require("pack_local.cache").read(plugin, key)` returns cached string data or `nil`.
- `write(plugin, key, data, cap?)` stores data atomically (write temp file, then rename).
- Reading an entry refreshes its mtime so it counts as recently used.
- Each plugin's folder is capped (default 20 MB); when it is over the cap the oldest entries are deleted first.
- The folder is listed once (at the first write of the session); after that a running total is kept in memory, so a write does not list or stat the folder. It is listed again when the total goes over the cap, every 64 writes (so writes from other Neovim instances cannot push it far past the cap), and after `clear`.
- If the folder disappears (deleted by hand), the next write recreates it.
- `clear(plugin?)` deletes one plugin's cache folder, or all pack-local caches.

## Storage
- Location: `stdpath("cache")/pack-local/<plugin>/` (usually `~/.cache/nvim/pack-local/<plugin>/`).
- Folders are created with mode `0700`, files with `0600`.
- Keys that are not filename-safe (or longer than 120 chars) are stored under their SHA-256.

## Commands
- `:PackLocalCacheClear` — clear every pack-local cache.
- `:PackLocalCacheClear <plugin>` — clear one plugin's cache (completes existing plugin folders).

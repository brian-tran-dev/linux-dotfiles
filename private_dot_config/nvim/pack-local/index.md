# pack-local

Plugins written for this config. Each folder has `specs/index.md` describing its features.

- [rules/index.md](rules/index.md) — rules every local plugin must follow (privacy/security, performance/Rust, structure).
- [core/specs/index.md](core/specs/index.md) — core: shared bounded cache, `:PackLocalCacheClear`, sanitize and debounce helpers.
- [md-render/specs/index.md](md-render/specs/index.md) — md-render: fast markdown rendering with aligned tables, Rust core + Lua fallback.
- [git-lens/specs/index.md](git-lens/specs/index.md) — git-lens: blame above each function/class/method and above the cursor line.
- [pack-ui/specs/index.md](pack-ui/specs/index.md) — pack-ui: dashboard for vim.pack (update, check, restore, clean, log).
- [pretty-hover/specs/index.md](pretty-hover/specs/index.md) — pretty-hover: merged multi-server LSP hover with doxygen/JSDoc rendering.
- [color-hl/specs/index.md](color-hl/specs/index.md) — color-hl: highlights hex colors and color names (colorizer replacement).
- [macro-slots/specs/index.md](macro-slots/specs/index.md) — macro-slots: macro recording slots and statusline (nvim-recorder replacement).
- [diff-view/specs/index.md](diff-view/specs/index.md) — diff-view: git diff, conflict and file-history views, single (VSCode) and multi-panel (JetBrains) modes, Rust diff engine.

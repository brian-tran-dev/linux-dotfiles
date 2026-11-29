# Structure Rules

How a plugin under `pack-local/` is laid out and loaded.

## Folder layout
- `pack-local/<name>/lua/<module>/` — Lua code; `<module>` is the `require` name.
- `pack-local/<name>/plugin/` — optional; only user-command definitions, no heavy work.
- `pack-local/<name>/rust/` — optional Rust source (`Cargo.toml`, `src/`); never a `target/` folder.
- `pack-local/<name>/lib/` — optional compiled library produced by the build command.
- `pack-local/<name>/specs/index.md` — links to every feature spec with a one-line description.
- `pack-local/<name>/specs/<feature>.md` — one file per feature.
- `pack-local/<name>/tests/` — headless tests runnable with `nvim --clean --headless -l <file>`.

## Feature spec format
- Title `# <Feature>`.
- Several `## <Section>` headings (e.g. Behavior, Keymaps, Options, Implementation, Edge cases).
- Each section is a bullet list describing what is implemented.

## Loading
- The loader lives in `lua/plugins/<name>.lua` (plain Lua, not a spec table).
- It calls `require("config.pack").add_local("<name>")`, then `require("<module>").setup({...})`, then defines keymaps.
- `setup()` must be idempotent and cheap; defer expensive work to first use or an autocmd.

## Index files
- Every `index.md` lists the files in its folder as links, each with a short description.

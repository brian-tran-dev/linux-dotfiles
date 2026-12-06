# Options

## Setup (defaults → this config)
- `slots = { "a", "b" }` → `{ "a", "b", "c" }`; only lowercase named registers are accepted.
- `dynamicSlots = "static"`.
- `lessNotifications = false` → `true`.
- `logLevel = vim.log.levels.INFO`.
- `clear = false` — empty all slots on setup.
- `useNerdfontIcons = true`.
- `performanceOpts = { countThreshold = 100, lazyredraw = true, noSystemClipboard = true, autocmdEventsIgnore = {…} }`.
- `mapping.addBreakPoint = "<F9>"` (was `##` before the F9 change).

## Keymaps (normal mode, set by setup)
- `q` Start/Stop Recording, `Q` Play Macro, `<C-q>` Switch Macro Slot.
- `cq` Edit Macro, `yq` Yank Macro, `dq` Delete All Macros.
- `<F9>` Insert Macro Breakpoint: mapped only while recording or playing (see [breakpoints.md](breakpoints.md)).
- Remap via `mapping = { startStopRecording = …, playMacro = …, switchSlot = …, editMacro = …, yankMacro = …, deleteAllMacros = …, addBreakPoint = … }`.

## Notifications
- Through `vim.notify` with title `macro-slots`; "nonessential" ones are hidden with `lessNotifications`.

## Storage
- Macros are ordinary named registers; Neovim's shada persists them between sessions (user's choice). The plugin itself writes no files.

## Dropped
- nvim-dap shared keymaps (`dapSharedKeymaps`).

## Tests
- `nvim --clean --headless -l pack-local/macro-slots/tests/test_macro_slots.lua` — recording, playback, breakpoints and the breakpoint mapping's lifecycle, slot management, performance mode options, lualine refresh (stubbed lualine).
- `nvim --clean --headless -l pack-local/macro-slots/tests/test_typed_keys.lua` — drives an embedded `nvim --embed` over RPC with `nvim_input`, like a TUI: `#` answers without waiting for 'timeoutlen', a typed recording with `## Heading` and `<F9>` plays back in steps, `<C-c>` during a performance run restores options and unmaps `<F9>`.

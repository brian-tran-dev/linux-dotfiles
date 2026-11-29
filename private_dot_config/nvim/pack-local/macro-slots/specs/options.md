# Options

## Setup (defaults → this config)
- `slots = { "a", "b" }` → `{ "a", "b", "c" }`; only lowercase named registers are accepted.
- `dynamicSlots = "static"`.
- `lessNotifications = false` → `true`.
- `logLevel = vim.log.levels.INFO`.
- `clear = false` — empty all slots on setup.
- `useNerdfontIcons = true`.
- `performanceOpts = { countThreshold = 100, lazyredraw = true, noSystemClipboard = true, autocmdEventsIgnore = {…} }`.

## Keymaps (normal mode, set by setup)
- `q` Start/Stop Recording, `Q` Play Macro, `<C-q>` Switch Macro Slot.
- `cq` Edit Macro, `yq` Yank Macro, `dq` Delete All Macros, `##` Insert Macro Breakpoint.
- Remap via `mapping = { startStopRecording = …, playMacro = …, switchSlot = …, editMacro = …, yankMacro = …, deleteAllMacros = …, addBreakPoint = … }`.

## Notifications
- Through `vim.notify` with title `macro-slots`; "nonessential" ones are hidden with `lessNotifications`.

## Storage
- Macros are ordinary named registers; Neovim's shada persists them between sessions (user's choice). The plugin itself writes no files.

## Dropped
- nvim-dap shared keymaps (`dapSharedKeymaps`).

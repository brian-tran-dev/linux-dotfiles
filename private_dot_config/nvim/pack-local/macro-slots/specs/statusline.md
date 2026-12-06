# Status line components

## recordingStatus()
- Empty when not recording.
- While recording: `<icon>  Recording… [a]` (nerd font icon U+F03D followed by two spaces).

## displaySlots()
- Empty while recording.
- Otherwise the slots with the active one in brackets: `<icon> [a]bc` (icon U+F00FD followed by a space).
- Without nerd font icons the prefix is `RECs `.
- Output format is identical to the user's nvim-recorder fork, so status line code only changes the module name to `macro_slots`.

## Refresh
- lualine shows the output cached at its last refresh (every 1000 ms in this config), so macro-slots asks it to redraw at once: `require("lualine").refresh({ place = { "statusline" }, force = true })` (`force` skips lualine's 16 ms queue).
- Called when recording starts (`RecordingEnter`), when it stops (scheduled after `RecordingLeave`, because `reg_recording()` is still set during that event) and when the slot is switched.
- Edit, yank and delete don't change either component's output, so they don't refresh.
- Only when lualine is already loaded (`package.loaded.lualine`), inside `pcall`; there is no dependency on lualine. A plain `'statusline'` expression is re-evaluated by Neovim's own redraw.

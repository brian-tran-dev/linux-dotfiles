# Status line components

## recordingStatus()
- Empty when not recording.
- While recording: `<icon>  Recording… [a]` (nerd font icon U+F03D followed by two spaces).

## displaySlots()
- Empty while recording.
- Otherwise the slots with the active one in brackets: `<icon> [a]bc` (icon U+F00FD followed by a space).
- Without nerd font icons the prefix is `RECs `.
- Output format is identical to the user's nvim-recorder fork, so status line code only changes the module name to `macro_slots`.

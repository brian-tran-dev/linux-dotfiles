# Recording

## Behavior
- `q` starts recording into the active slot's register (`qa`, `qb`, …) and stops it when pressed again.
- The stop key is recorded by Vim; it is stripped from the end of the register afterwards.
- Starting resets the breakpoint counter.
- `RecordingEnter` / `RecordingLeave` autocmds (augroup `macro_slots`) map/unmap the breakpoint key and refresh the status line, whichever way the recording started or stopped.
- With `lessNotifications = true` (this config) starting is silent and "Recorded [a]" is not shown.

## Aborted recordings
- If nothing was recorded, the previous macro is restored and "Recording aborted." is shown.

## Rotating slots
- `dynamicSlots = "rotate"` advances to the next slot before each new recording (not before the very first one).
- An aborted recording moves back to the previous slot.
- Default (and this config): `"static"`.

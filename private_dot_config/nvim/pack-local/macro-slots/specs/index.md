# macro-slots — feature specs

Record and play macros through a few register slots. Reimplements nvim-recorder with the user's fork changes; nvim-dap integration dropped.

- [recording.md](recording.md) — start/stop recording, rotating slots, aborted recordings.
- [playback.md](playback.md) — playing with counts, the performance mode for large counts.
- [breakpoints.md](breakpoints.md) — `<F9>` breakpoints (mapped only during macros) and step-wise playback.
- [slot-management.md](slot-management.md) — switching, editing, yanking and deleting slots.
- [statusline.md](statusline.md) — `recordingStatus()` and `displaySlots()` output.
- [options.md](options.md) — setup options, keymaps, notifications, storage.

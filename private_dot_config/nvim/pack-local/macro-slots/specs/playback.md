# Playback

## Behavior
- `Q` plays the active slot; `[count]Q` plays it count times (`normal! {count}@{reg}`).
- Playing while recording stops the recording, empties the slot (it would contain the recursion) and shows an error.
- An empty slot shows a warning.

## Performance mode
- Used when count ≥ `performanceOpts.countThreshold` (100).
- Temporarily sets `lazyredraw`, clears `clipboard` (`noSystemClipboard`) and sets `eventignore` to `TextChangedI, TextChanged, InsertLeave, InsertEnter, InsertCharPre`.
- Runs after 500 ms so the "Running macro with performance optimizations…" notice can show (suppressed with `lessNotifications`).
- All options are restored afterwards, also if the macro errors.

## Fix vs. nvim-recorder
- nvim-recorder read `noSystemclipboard` (typo), so the clipboard optimization never ran; it does here.

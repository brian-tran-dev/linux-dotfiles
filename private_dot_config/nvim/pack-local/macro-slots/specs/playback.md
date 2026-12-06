# Playback

## Behavior
- `Q` plays the active slot; `[count]Q` plays it count times (`normal! {count}@{reg}`).
- Playing while recording stops the recording, empties the slot (it would contain the recursion) and shows an error.
- An empty slot shows a warning.
- The breakpoint key is mapped for the duration of every playback (see [breakpoints.md](breakpoints.md)).
- An error inside the macro is raised again after the cleanup (shown as an error message).

## Performance mode
- Used when count ≥ `performanceOpts.countThreshold` (100).
- Temporarily sets `lazyredraw`, clears `clipboard` (`noSystemClipboard`) and adds `TextChangedI, TextChanged, InsertLeave, InsertEnter, InsertCharPre` to the user's `eventignore` (their entries are kept; with `all,-Event` the exclusions for these events are dropped for the run).
- The options are set right before the macro runs, inside the same function, and every one is restored to its exact previous value afterwards, also if the macro errors or is interrupted; an error is shown as a notification.
- With `lessNotifications` (this config) the "Running macro with performance optimizations…" notice is hidden, so the macro runs at once.
- Otherwise the notice is shown and the run starts 500 ms later so it can be displayed first; nothing is changed before then.

## Fix vs. nvim-recorder
- nvim-recorder read `noSystemclipboard` (typo), so the clipboard optimization never ran; it does here.
- nvim-recorder replaced `eventignore` with its own list and set the options before the 500 ms wait; here they are merged and set only for the run.

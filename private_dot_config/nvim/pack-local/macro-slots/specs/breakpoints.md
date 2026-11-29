# Breakpoints

## Behavior
- Pressing `##` while recording adds a breakpoint marker (the keys themselves are recorded); notifies "Macro breakpoint added."
- Pressing `##` outside a recording or playback warns.
- `Q` without a count on a macro with breakpoints plays only up to the next breakpoint.
- Each part shows "Reached Breakpoint #N"; the last part shows "Reached end of macro" and resets the counter.
- The full macro is restored in the register after each partial run.
- A count (`3Q`) ignores breakpoints and plays the whole macro.
- Switching, editing, yanking or deleting resets the breakpoint counter.

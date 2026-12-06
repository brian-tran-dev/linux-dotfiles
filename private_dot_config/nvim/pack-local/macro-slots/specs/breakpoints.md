# Breakpoints

## Behavior
- Pressing `<F9>` while recording adds a breakpoint marker (the key itself is recorded); notifies "Macro breakpoint added."
- `Q` without a count on a macro with breakpoints plays only up to the next breakpoint.
- Each part shows "Reached Breakpoint #N"; the last part shows "Reached end of macro" and resets the counter.
- The full macro is put back in the register after each partial run, also when the part errors.
- A count (`3Q`) ignores breakpoints and plays the whole macro; the recorded `<F9>` does nothing.
- Switching, editing, yanking or deleting resets the breakpoint counter.

## Keymap
- `<F9>` (`mapping.addBreakPoint`) is mapped in normal mode only while a recording runs or while `Q` plays a macro; outside macros it is not mapped and does nothing.
- Mapped on `RecordingEnter`, unmapped on `RecordingLeave`, so it also follows recordings started or stopped without `q`.
- Mapped around every playback from `Q` (all modes: once, count, step, performance) and unmapped afterwards even when the macro errors or is interrupted with `<C-c>`; nested playbacks (a macro that presses `Q`) keep it until the outermost one ends.
- During playback the mapping must exist: an unmapped `<F9>` beeps, which aborts the macro.
- A user-configured key works the same way; a global mapping that was already on that key is restored when the breakpoint mapping is removed.

## Implementation
- Playback splits `keytrans(macro)` on the key's `keytrans()` form (`<F9>`). Typed text can't produce that string (`<` becomes `<lt>`), so `##` typed in insert mode (markdown headings) is not a breakpoint.
- Pressing `<F9>` in insert mode while recording inserts the text `<F9>` but records the key, so it splits playback there too.

## Edge cases
- Breakpoints used to be `##` (mapped permanently, which made `#` wait for 'timeoutlen'). Macros recorded with `##` breakpoints now play `##` as two `#` searches: re-record them with `<F9>`.
- Playing a macro that contains `<F9>` with a plain `@a` stops at the first breakpoint, since the key is not mapped then; use `Q`.
- A custom key that can be typed as text (e.g. `<Space>b`) would split playback wherever that text was typed; pick a key that has no text form.

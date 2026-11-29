# Slot management

## Switch
- `<C-q>` moves to the next slot (wraps around) and shows its content (nonessential notification).

## Edit
- `cq` opens `vim.ui.input` with the macro in readable form (`A!<Esc>j`).
- Prompt `Edit Macro [a]:`, or `Edit Macro:` when only one slot is configured.
- The edited text is converted back with `nvim_replace_termcodes`, so special keys work (upstream fix #31).

## Yank
- `yq` copies the readable macro without breakpoint markers.
- Goes to `+` when 'clipboard' contains `unnamed`/`unnamedplus`, otherwise to `"`.
- Empty slot warns.

## Delete
- `dq` empties every slot register.

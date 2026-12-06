# Editing

## Motion (`lua/plugins/motion.lua`)
- leap: `s` jump in the current window (normal/visual/operator), `S` jump to other windows; repeatable via vim-repeat.
- nvim-surround v3 with defaults (`ys`, `ds`, `cs`, visual `S`).
- targets.vim: extra text objects (pairs, quotes, separators, arguments).

## Pairs & tags (`lua/plugins/autoclose.lua`)
- autoclose.nvim closes brackets and quotes.
- nvim-ts-autotag closes tags; in HTML also renames the pair and closes on `</`.

## Refactoring
- `<leader>rn` live rename, `<leader>la` code actions, `<leader>rf` format (see [formatting.md](formatting.md)).

## Macros
- macro-slots (pack-local, replaces nvim-recorder): slots `a`, `b`, `c`.
- `q` start/stop recording, `Q` play (count supported), `<C-q>` switch slot, `cq` edit, `yq` yank, `dq` delete all, `<F9>` breakpoint.
- `<F9>` is mapped only while recording or while `Q` plays a macro; outside macros it does nothing, and `#` no longer waits for 'timeoutlen'.
- Breakpoints used to be `##`: macros recorded with `##` breakpoints play the `##` as two `#` searches now, so re-record them with `<F9>`. `## ` typed in insert mode (markdown headings) is plain text and no longer splits playback.
- Play macros that contain breakpoints with `Q`: a plain `@a` stops at the first `<F9>`, since the key is not mapped then.
- Recording state and slots are shown in the statusline; macro-slots asks lualine to redraw as soon as they change.
- Macros are normal registers, so they persist across sessions through shada.
- Details: [../pack-local/macro-slots/specs/index.md](../pack-local/macro-slots/specs/index.md).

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
- `q` start/stop recording, `Q` play (count supported), `<C-q>` switch slot, `cq` edit, `yq` yank, `dq` delete all, `##` breakpoint.
- Recording state and slots are shown in the statusline.
- Macros are normal registers, so they persist across sessions through shada.
- Details: [../pack-local/macro-slots/specs/index.md](../pack-local/macro-slots/specs/index.md).

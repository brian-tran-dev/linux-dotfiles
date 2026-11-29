# Folding

## Provider
- Native folding in `lua/config/fold.lua` (replaces nvim-ufo, same behavior).
- Treesitter folds (`vim.treesitter.foldexpr()`) when the buffer has a parser, otherwise `foldmethod=indent`.

## Display
- Folded line shows the fold's first line with its syntax highlighting, followed by ` ⋯ ` (`FoldEllipsis`, linked to Comment).
- Rest of the folded line is blank (`fillchars` fold = space); background from `Folded`.
- Opening a fold with `zo`/`zO`/`za`/`zA`/`zv` highlights the opened range for 400 ms (`FoldOpened`).

## Levels
- `foldlevel = 99`, `foldlevelstart = 99`, no fold column — files open unfolded.
- `zR` opens and `zM` closes all folds without changing `foldlevel`.

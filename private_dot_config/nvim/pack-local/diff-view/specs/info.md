# Commit info (`:dinfo`)

## Window
- Session-local command, in every session kind. Opens a focused floating window centred over the main area; `q`, normal-mode `<Esc>`, or `:dinfo` again close it. Leaving the window also closes it.
- PencilSoft-style soft wrap set directly on the window (`wrap`, `linebreak`, `breakindent`; `j`/`k`, arrows, `0`, `$` move by screen line); works without vim-pencil.
- Read-only: edit keys do nothing (no error); `v`/`V`/`<C-v>`, `y`, `/` search and mouse selection work. `<Esc>` in visual mode only leaves visual mode.
- `<leader>j` / `<leader>k` move between sections; "No more sections" at either end.

## Sections
- Header first, then the current (right/new) commit's message body, then the other commit's body. An empty body shows a dim "(no description)", so the number of sections is always the same.
- Header lines per commit: label, short hash, title; then author · relative date (exact date); branches when known; "Committed by …" when the committer differs from the author.
- Merge commit on the new side: the header lists both parents; the old side is the first parent.
- Same commit on both sides: one commit and the line "Both sides are the same commit".

## Per session kind
- Working changes (`:diffCommit` default): branch name with ahead/behind its upstream "(as of your last fetch)", staged / unstaged / untracked counts, then `HEAD`'s commit and body. Detached HEAD shows "detached at <hash>"; a repository without commits shows "No commits yet on <branch>"; a rebase or bisect in progress is named.
- `:dnow`: new = `HEAD`, old = its first parent.
- `:dsingle`: new = the chosen commit, old = its first parent; the heading names it by short hash (`abc1234~1 → abc1234`, or `abc1234 (first commit)`).
- `:dcmp <a> <b>`: new = `<b>`, old = `<a>`, plus "X ahead, Y behind · common ancestor <hash>" and a 4th section listing commits only in the new side, then only in the old side (500 each at most, then "… N more").
- `:diffLog`: "this" = the selected commit, "prev" = the commit that last changed the file before it (the next older entry in the list), with "was <old path>" after a rename. On the commit that created the file there is only one commit.
- `:diffConflict`: plain words instead of ours/theirs — "incoming" (the change being applied) and "onto", each naming the pane it is in; the incoming commit's body comes first. The header names the operation: merging, rebasing (step N of M), cherry-picking, reverting, applying a patch (`git am`), applying a stash (one section: git does not record which stash), or the conflict marker labels when unknown. Operation state is read read-only from the git directory.

## Message bodies
- Highlighted as markdown with a per-body treesitter string parser: headings, lists, code spans, emphasis, quotes, links, and fenced code blocks in their language when the parser is installed. No filetype is set on the window and nothing is concealed, so copied text is exact. Tables are shown as written.
- Each body is parsed separately (an unclosed code block cannot spill into the next section); bodies over 5,000 lines are shown plain.
- Trailers (`Signed-off-by:`, `Co-authored-by:` …) are plain body text.

## Safety
- All commit text is sanitized (control characters and escape sequences removed) before display.
- No signature checks (no gpg), no network; commit text comes from local git only.

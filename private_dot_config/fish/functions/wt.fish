# Jump to a git worktree of the current repo by part of its path: wt sbg-3
# With no argument, jumps to the main checkout (git lists it first).
function wt
    set -l dir (git worktree list | string match -e -- "$argv[1]" | head -1 | string split -f1 ' ')
    if test -z "$dir"
        echo "wt: no worktree matches '$argv[1]'" >&2
        return 1
    end
    z $dir
end

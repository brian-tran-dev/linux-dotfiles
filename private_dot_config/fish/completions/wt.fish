# Suggests the current repo's worktrees for wt, by folder name, with each one's branch.
function __wt_worktrees
    git worktree list 2>/dev/null | while read -l dir sha branch
        printf '%s\t%s\n' (path basename $dir) (string trim -c '[]' -- $branch)
    end
end

complete -c wt -f -a '(__wt_worktrees)'

#!/usr/bin/env bash
# git wt-clean-builds against throwaway repositories, see fixture.sh
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

new_repo() {
    git init -q "$1"
    put "$1/package.json" '{}'
    put "$1/.gitignore" $'node_modules/\ndist/'
    git -C "$1" add .
    git -C "$1" commit -qm initial
}

excluded="$FIXTURES/excluded"
new_repo "$excluded"
git -C "$excluded" worktree add -q "$FIXTURES/excluded-wt" -b other
put "$excluded/dist/bundle.js"
put "$FIXTURES/excluded-wt/dist/bundle.js"
age "$excluded" "$FIXTURES/excluded-wt"
(cd "$excluded" && git-worktree-clean-builds --all-worktrees --exclude "$FIXTURES/excluded-wt" --apply > /dev/null)
check "a checkout below --exclude is left alone" exists "$FIXTURES/excluded-wt/dist"
check "the other checkouts are cleaned" missing "$excluded/dist"

finish

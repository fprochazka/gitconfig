#!/usr/bin/env bash
# git wt-cleanup against throwaway repositories, see fixture.sh
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

main="$FIXTURES/repo"
git init -q "$main"
put "$main/.gitignore" $'dist/\ndata/\n*.local'
put "$main/package.json" '{}'
git -C "$main" add .
git -C "$main" commit -qm initial

# Create a worktree with a merged branch and set wt to its path
# Usage: new_worktree <name>
new_worktree() {
    wt="$FIXTURES/$1"
    git -C "$main" worktree add -q "$wt" -b "$1"
}
# Clean up $wt without a terminal, output in $FIXTURES/log
# Usage: cleanup [option...]
# shellcheck disable=SC2120 # the options are for some tests only
cleanup() { (cd "$wt" && git-worktree-cleanup --yes-safe "$@") > "$FIXTURES/log" 2>&1 < /dev/null; }

new_worktree plain
put "$wt/dist/bundle.js"
put "$wt/settings.local" same
put "$main/settings.local" same
check "a worktree with only build output and copies goes" cleanup
check "... completely" missing "$wt"

new_worktree changed-copy
put "$wt/settings.local" diff
cleanup || true
check "a file that differs from the main checkout at the same size is kept" exists "$wt/settings.local"

new_worktree linked-main
put "$wt/data/only-copy"
ln -s "$wt/data" "$main/data"
cleanup || true
check "a main checkout that links into the worktree holds no second copy" exists "$wt/data/only-copy"
rm "$main/data"

# Something writes an ignored file after the listing: a git that does so when the run gets to the
# unsaved changes, right after it
new_worktree late-write
real_git=$(command -v git)
cat > "$FIXTURES/stubs/git" <<STUB
#!/bin/bash
[[ " \$* " != *" --untracked-files=no "* ]] || echo late > "$wt/late.local"
exec "$real_git" "\$@"
STUB
chmod +x "$FIXTURES/stubs/git"
cleanup || true
rm "$FIXTURES/stubs/git"
check "a file written after the listing stops the removal" exists "$wt/late.local"
check "... of the whole worktree" exists "$wt/.git"

finish

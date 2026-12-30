#!/usr/bin/env bash
# git wt-clean-builds against throwaway repositories, see fixture.sh
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

new_repo() {
    git init -q "$1"
    put "$1/package.json" '{}'
    put "$1/.gitignore" $'node_modules/\ndist/\nbuild/\ntarget/\n.next/\nvendor/\ndata/'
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

repo="$FIXTURES/repo"
new_repo "$repo"
put "$repo/tools/readme.txt"
put "$repo/service/pom.xml"
git -C "$repo" add . && git -C "$repo" commit -qm more
output=(dist node_modules service/target tools/node_modules)
data=(data/renders/build data/x/dist data/x/node_modules vendor/pkg/build tools/dist service/build .next/build new/dist new/node_modules -dash/build)
for dir in "${output[@]}" "${data[@]}"; do put "$repo/$dir/file"; done
put "$repo/data/x/package.json" '{}'
put "$repo/new/package.json" '{}'
put "$repo/-dash/package.json" '{}'
ln -s "$FIXTURES/outside" "$repo/build"
put "$FIXTURES/outside/file"
age "$repo"
(cd "$repo" && git-worktree-clean-builds -q) > "$FIXTURES/dry.log" 2>&1
for dir in "${output[@]}"; do check "a dry run keeps $dir" exists "$repo/$dir/file"; done
(cd "$repo" && git-worktree-clean-builds -q --apply) > "$FIXTURES/apply.log" 2>&1
for dir in "${output[@]}"; do check "goes: $dir" missing "$repo/$dir"; done
for dir in "${data[@]}"; do check "stays: $dir" exists "$repo/$dir/file"; done
check "stays: a symlink named build" test -L "$repo/build"
check "-q lists what was left alone" grep -q "left alone $repo/tools/dist/ (.*): no tracked build file beside it" "$FIXTURES/apply.log"
check "-q sums up what lies in one data folder" grep -q "left alone $repo/data/ (.*): 3 dirs" "$FIXTURES/apply.log"
check "the total counts it" grep -qE '^Left alone: 9 dir\(s\).* \([1-9][0-9]* bytes\)$' "$FIXTURES/apply.log"
check "what is left alone is not counted as freed" grep -q '^Total: 4 dir(s)' "$FIXTURES/apply.log"
[[ "$FAILED" -eq 0 ]] || cat "$FIXTURES/apply.log"

unreadable="$FIXTURES/unreadable"
new_repo "$unreadable"
put "$unreadable/dist/file"
age "$unreadable"
chmod 000 "$unreadable/dist"
(cd "$unreadable" && git-worktree-clean-builds -q --apply) > /dev/null 2>&1 || true
check "stays: a dist folder it cannot read" exists "$unreadable/dist"

killed="$FIXTURES/killed"
new_repo "$killed"
git init -q "$killed/node_modules/clone"
age "$killed"
cat > "$FIXTURES/stubs/dirname" <<'STUB'
#!/bin/bash
[[ "$*" != "-- node_modules" ]] || { kill -9 $PPID; exit 1; }
exec /usr/bin/dirname "$@"
STUB
chmod +x "$FIXTURES/stubs/dirname"
(cd "$killed" && git-worktree-clean-builds --apply) > /dev/null 2>&1 || true
rm "$FIXTURES/stubs/dirname"
check "stays: a folder whose check was killed" exists "$killed/node_modules/clone"

magic="$FIXTURES/magic"
new_repo "$magic"
put "$magic/.gitignore" /build/
put "$magic/:/package.json" '{}'
git -C "$magic" --literal-pathspecs add . && git -C "$magic" commit -qm magic
put "$magic/build/a"
put "$magic/:/build/notes"
age "$magic"
(cd "$magic" && git-worktree-clean-builds --apply) > /dev/null 2>&1 || true
check "stays: a folder git does not ignore, below a directory named :" exists "$magic/:/build/notes"
check "goes: the ignored folder with the same path from the top" missing "$magic/build"

partly="$FIXTURES/partly"
new_repo "$partly"
printf 'data/*\n!data/package.json\nlogs/**\n!logs/package.json\n' > "$partly/.gitignore"
put "$partly/data/package.json" '{}'
put "$partly/logs/package.json" '{}'
git -C "$partly" add . && git -C "$partly" commit -qm partly
put "$partly/data/dist/render.png"
put "$partly/logs/dist/render.png"
age "$partly"
(cd "$partly" && git-worktree-clean-builds --apply) > /dev/null 2>&1 || true
check "stays: dist in a folder ignored as data/* but for its package.json" exists "$partly/data/dist"
check "stays: dist in a folder ignored as logs/** but for its package.json" exists "$partly/logs/dist"

# A bin/ whose library is older than the rule
mkdir -p "$FIXTURES/old-bin/lib"
cp "$BIN/git-worktree-clean-builds" "$FIXTURES/old-bin/"
sed 's/^is_build_output()/is_something_else()/' "$BIN/lib/common.sh" > "$FIXTURES/old-bin/lib/common.sh"
put "$excluded/dist/bundle.js"
age "$excluded"
(cd "$excluded" && "$FIXTURES/old-bin/git-worktree-clean-builds" --apply) > /dev/null 2>&1 && status=0 || status=$?
check "without the shared rule it refuses to run" test "$status" -ne 0
check "... and deletes nothing" exists "$excluded/dist"

finish

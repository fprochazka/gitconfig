#!/usr/bin/env bash
# git wt-cleanup against throwaway repositories, see fixture.sh
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"

main="$FIXTURES/repo"
git init -q "$main"
put "$main/.gitignore" $'out/\ndist/\nbuild/\ntarget/\ncoverage/\ndata/\nlogs/*\n!logs/package.json\nnode_modules\n.idea/*\n!.idea/shared.xml\n*.class\n*.project\n*.local'
put "$main/package.json" '{}'
put "$main/site/next.config.js"
put "$main/service/pom.xml"
put "$main/tools/readme.txt"
put "$main/.idea/shared.xml"
put "$main/holds-tracked/package.json"
put "$main/logs/package.json" '{}'
put "$main/holds-tracked/dist/.gitkeep"
git -C "$main" add .
git -C "$main" add -f holds-tracked/dist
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

new_worktree local-data-sources
put "$wt/.idea/dataSources.local.xml"
cleanup || true
check "a worktree with only the local data source state goes completely" missing "$wt"

new_worktree data-sources
put "$wt/.idea/dataSources.xml"
put "$wt/.idea/dataSources.local.xml"
cleanup || true
check "the data sources themselves are kept" exists "$wt/.idea/dataSources.xml"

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

# Everything the rule decides in one worktree: what is build output goes, the rest stays in place
new_worktree rule
newline=$'new\nline'
output=(
    dist/bundle.js
    node_modules/pkg/dist/index.js
    node_modules/pkg/data/file
    dist/data/out/generated
    site/out/index.html
    service/target/app.jar
    service/Main.class
    coverage/lcov.info
    .idea/modules.xml
    .idea/rule.iml
    .idea/modules/app/app.main.iml
    .idea/libraries/Maven__junit.xml
    .idea/dataSources.local.xml
    tools/__pycache__/a.pyc
)
data=(
    data/renders/cloud/scene/out/image.png
    data/x/package.json
    data/x/dist/a
    data/node_modules/a
    data/.idea/a
    data/A.class
    "data/with space/out/a b"
    "data/$newline/out/a"
    "data/$newline/out/$newline"
    data/-dash/out/-a
    "with space/out/a"
    "$newline/dist/a"
    -dash/build/a
    out/image.png
    tools/out/image.png
    tools/dist/a
    service/build/a
    service/dist/a
    untracked-js/dist/a
    untracked-js/node_modules/a
    holds-tracked/dist/a
    tools/thesis.project
    logs/dist/a
    .idea/workspace.xml
    .idea/shelf/Changes/shelved.patch
    .idea/shelf/Changes/module.iml
    .idea/httpRequests/a.http
    .idea/runConfigurations/app.xml
    .idea/dataSources.xml
    .idea/dataSources/schema.xml
    .idea/shelf/dataSources.local.xml
    tools/.idea/dataSources.local.xml
    site/.idea/dataSources.local.xml
    tools/dataSources.local.xml
    .idea/libraries/own.xml
    .settings/org.eclipse.jdt.core.prefs
)
for file in "${output[@]}" "${data[@]}"; do put "$wt/$file"; done
put "$wt/untracked-js/package.json" '{}'
put "$wt/tools/package.json" '{}'
put "$wt/elsewhere/file"
ln -s ../elsewhere "$wt/holds-tracked/node_modules"
put "$FIXTURES/outside/file"
ln -s "$FIXTURES/outside" "$wt/build"
put "$main/.idea/inspectionProfiles/profile.xml"
ln -s "$main/.idea/inspectionProfiles" "$wt/.idea/inspectionProfiles"
mkdir -p "$main/data/same" "$wt/data/same/out" "$main/data/same/out"
put "$wt/data/same/out/copy" 12345
put "$main/data/same/out/copy" 12345
put "$wt/data/same/out/edited" 12345
put "$main/data/same/out/edited" 54321
age "$wt"
check "a worktree with build output and data is cleaned up" cleanup
check "... and is no worktree any more" missing "$wt/.git"
for file in "${output[@]}"; do check "$(printf 'goes: %q' "$file")" missing "$wt/$file"; done
for file in "${data[@]}" untracked-js/package.json; do check "$(printf 'stays: %q' "$file")" exists "$wt/$file"; done
check "stays: a symlink named node_modules" test -L "$wt/holds-tracked/node_modules"
check "stays: a symlink named build" test -L "$wt/build"
check "stays: what that symlink points to" exists "$FIXTURES/outside/file"
check "goes: a symlink to the same path in the main checkout" missing "$wt/.idea/inspectionProfiles"
check "goes: a copy of the same path in the main checkout" missing "$wt/data/same/out/copy"
check "stays: a file of the same size with other content than in the main checkout" exists "$wt/data/same/out/edited"

new_worktree unmerged
git -C "$wt" commit -q --allow-empty -m "not merged"
put "$wt/data/out/image.png"
age "$wt"
cleanup --force || true
check "--force keeps data in place" exists "$wt/data/out/image.png"

new_worktree untracked-build-file
put "$wt/lib/readme.txt"
git -C "$wt" add lib && git -C "$wt" commit -qm lib && git -C "$main" merge -q untracked-build-file
put "$wt/lib/package.json" '{}'
put "$wt/lib/dist/a"
age "$wt"
cleanup || true
check "dist beside an untracked package.json is kept" exists "$wt/lib/dist/a"

# The build file beside dist exists only on the main branch, so only there dist is build output
new_worktree copy-is-output
git -C "$main" checkout -q -b docs && put "$main/docs/package.json" '{}'
git -C "$main" add docs && git -C "$main" commit -qm docs && git -C "$main" checkout -q master && git -C "$main" merge -q docs
put "$wt/docs/dist/thesis.md" "same content"
put "$main/docs/dist/thesis.md" "same content"
age "$wt"
cleanup || true
check "a copy that is build output in the main checkout does not count" exists "$wt/docs/dist/thesis.md"

new_worktree unreadable
put "$wt/data/out/image.png"
chmod 000 "$wt/data/out"
cleanup || true
check "a worktree with a directory it cannot read is left alone" exists "$wt/.git"
( source "$BIN/lib/common.sh"; list_worktree_keeper_files "$wt" "$main" ) > /dev/null 2>&1 && status=0 || status=$?
check "... and the listing of its files fails" test "$status" -ne 0
chmod 700 "$wt/data/out"

new_worktree outer
git -C "$main" worktree add -q "$wt/.worktrees/inner" -b inner
put "$wt/.worktrees/removed/.worktree-archived"
put "$wt/.worktrees/removed/plan.md"
cleanup || true
check "a worktree that holds another one is left alone" exists "$wt/.worktrees/inner/.git"
git -C "$main" worktree remove "$wt/.worktrees/inner"
age "$wt"
cleanup || true
check "the kept files of a worktree removed inside it stay" exists "$wt/.worktrees/removed/plan.md"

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

# A full disk or a file size limit must not turn into a short list of files worth keeping
new_worktree cut-short
for number in {100..139}; do put "$wt/out/file-$number"; put "$wt/tools/out/file-$number"; done
( trap '' XFSZ; ulimit -f 1; source "$BIN/lib/common.sh"; list_worktree_keeper_files "$wt" "$main" 2> /dev/null; echo "done" >&2 ) 2> "$FIXTURES/status" | cat > "$FIXTURES/list" || true
listed=$(grep -zc file- "$FIXTURES/list") || true
check "a listing whose temp files are cut at a size limit fails or is complete" test ! -s "$FIXTURES/status" -o "$listed" -eq 80
( source "$BIN/lib/common.sh"; if list_worktree_keeper_files "$wt" "$main" > /dev/full 2> /dev/null; then exit 1; fi ) && status=0 || status=$?
check "a listing that cannot be written fails" test "$status" -eq 0

git init -q "$FIXTURES/library"
put "$FIXTURES/library/.gitignore" out/
git -C "$FIXTURES/library" add . && git -C "$FIXTURES/library" commit -qm initial
git config --global protocol.file.allow always
new_worktree submodule
git -C "$wt" submodule --quiet add "$FIXTURES/library" library
git -C "$wt" commit -qm submodule && git -C "$main" merge -q submodule
put "$wt/library/out/image.png"
age "$wt"
cleanup || true
check "a worktree with an ignored out folder without a build file in a submodule is left alone" exists "$wt/library/out/image.png"

new_worktree replaced-late
put "$wt/data/plan.md" old
age "$wt"
cat > "$FIXTURES/stubs/git" <<STUB
#!/bin/bash
if [[ " \$* " == *" --untracked-files=no "* ]] && compgen -G "$FIXTURES/.worktree-keep.*/data/plan.md" > /dev/null; then
    echo new > "$wt/data/.saving" && mv "$wt/data/.saving" "$wt/data/plan.md"
fi
exec "$real_git" "\$@"
STUB
chmod +x "$FIXTURES/stubs/git"
cleanup || true
rm "$FIXTURES/stubs/git"
check "a kept file replaced after it was copied keeps its new content" test "$(cat "$wt/data/plan.md")" = new

# Something changes while the force question waits, or while the kept files are copied: a git
# and a cp that do it when they are called
new_worktree submodule-late
git -C "$wt" submodule --quiet update --init library
age "$wt"
cat > "$FIXTURES/stubs/git" <<STUB
#!/bin/bash
[[ " \$* " != *" worktree remove $wt "* ]] || { mkdir -p "$wt/library/out"; echo new > "$wt/library/out/late"; }
exec "$real_git" "\$@"
STUB
chmod +x "$FIXTURES/stubs/git"
(cd "$wt" && printf 'y\ny\ny\n' | git-worktree-cleanup) > "$FIXTURES/log" 2>&1 || true
rm "$FIXTURES/stubs/git"
check "a file written into a submodule while the force question waits stops the removal" exists "$wt/library/out/late"

new_worktree tracked-late
put "$wt/data/out/image.png"
age "$wt"
cat > "$FIXTURES/stubs/cp" <<STUB
#!/bin/bash
/usr/bin/cp "\$@" && echo edited > "$wt/tools/readme.txt"
STUB
chmod +x "$FIXTURES/stubs/cp"
cleanup || true
rm "$FIXTURES/stubs/cp"
check "a tracked file edited while the kept files are copied stops the removal" exists "$wt/tools/readme.txt"

new_worktree looks-bare
put "$wt/tools/objects/a"
put "$wt/tools/refs/b"
git -C "$wt" add tools && git -C "$wt" commit -qm folders && git -C "$main" merge -q looks-bare
put "$wt/tools/notes.txt"
age "$wt"
cleanup || true
check "a source folder with objects/ and refs/ is no repository: the worktree goes" missing "$wt/.git"
check "... and the file beside them stays" exists "$wt/tools/notes.txt"

new_worktree clone-in-both
git init -q "$main/data/clone"
put "$main/data/clone/readme.txt"
git -C "$main/data/clone" add . && git -C "$main/data/clone" commit -qm initial
mkdir -p "$wt/data" && cp -a "$main/data/clone" "$wt/data/"
git -C "$wt/data/clone" commit -q --allow-empty -m "local work"
age "$wt" "$main"
cleanup || true
check "a clone that shares files with the one in the main checkout stays a repository" test "$(git -C "$wt/data/clone" log -1 --format=%s)" = "local work"
git clone -q --bare "$FIXTURES/library" "$main/data/both.git"
new_worktree bare-in-both
mkdir -p "$wt/data" && cp -a "$main/data/both.git" "$wt/data/"
put "$wt/data/both.git/hooks/own-hook"
age "$wt" "$main"
cleanup || true
check "... and a bare one too, when only a hook differs" exists "$wt/data/both.git/HEAD"

new_worktree holds-clones
git clone -q "$FIXTURES/library" "$wt/data/clone"
git -C "$wt/data/clone" remote remove origin && git -C "$wt/data/clone" pack-refs --all
age "$wt"
cleanup || true
check "a clone worth keeping stays a repository" test "$(git -C "$wt/data/clone" rev-parse --show-toplevel)" = "$wt/data/clone"
new_worktree holds-bare
git clone -q --bare "$FIXTURES/library" "$wt/data/bare.git"
age "$wt"
cleanup || true
check "... and a bare one too" test "$(git -C "$wt/data/bare.git" rev-parse --is-bare-repository)" = true

new_worktree dry-run
age "$wt" "$main"
touch -d '-30 days' "$wt/tools/readme.txt"
cleanup -n || true
check "a dry run rewrites no index" test -z "$(find "$main/.git" -name index -newermt '-20 days')"

put "$main/.worktrees/orphan/clone/file"
git init -q "$main/.worktrees/orphan/clone"
(cd "$main" && git-worktree-cleanup -n) > "$FIXTURES/log" 2>&1 < /dev/null || true
check "the question about orphaned directories names a repository in them" grep -q "holds a git repository: $main/.worktrees/orphan/clone" "$FIXTURES/log"

new_worktree copy-in-clone
git init -q "$main/data/own-clone"
put "$main/data/own-clone/dist/thesis" same
put "$wt/data/own-clone/dist/thesis" same
age "$wt" "$main"
cleanup || true
check "a copy inside a clone below the main checkout does not count" exists "$wt/data/own-clone/dist/thesis"

# Symlinks in the main checkout: its "copy" is a file in another worktree, outside of every
# checkout, or in its own build output
new_worktree other-copy
put "$wt/dist/thesis" same
put "$FIXTURES/outside-copy/thesis" same
put "$main/dist/thesis" same
mv "$main/data" "$main/data-before"
linked_wt="$wt"
for target in "$linked_wt/dist" "$FIXTURES/outside-copy" "$main/dist"; do
    new_worktree "linked-data-$(basename "$(dirname "$target")")"
    put "$wt/data/thesis" same
    ln -s "$target" "$main/data"
    age "$wt" "$main"
    cleanup || true
    rm "$main/data"
    check "a copy the main checkout only links to, in $(basename "$(dirname "$target")")/$(basename "$target"), does not count" exists "$wt/data/thesis"
done
mv "$main/data-before" "$main/data"

# A submodule that tracks a part of .idea/, so that git lists the ignored files in it one by one
git init -q "$FIXTURES/with-idea"
put "$FIXTURES/with-idea/.idea/dataSources.xml"
put "$FIXTURES/with-idea/.idea/.gitignore" /dataSources.local.xml
git -C "$FIXTURES/with-idea" add . && git -C "$FIXTURES/with-idea" commit -qm initial
new_worktree submodule-idea
git -C "$wt" submodule --quiet add "$FIXTURES/with-idea" with-idea
git -C "$wt" commit -qm submodule && git -C "$main" merge -q submodule-idea
put "$wt/with-idea/.idea/dataSources.local.xml"
age "$wt"
cleanup || true
check "the local data source state of a submodule is kept" exists "$wt/with-idea/.idea/dataSources.local.xml"

# A directory whose name git reads as "from the top of the repository" when it is given a path
main="$FIXTURES/magic"
git init -q "$main"
put "$main/.gitignore" /build/
put "$main/package.json" '{}'
put "$main/:/package.json" '{}'
git -C "$main" --literal-pathspecs add . && git -C "$main" commit -qm initial
new_worktree magic-path
put "$wt/build/a"
put "$wt/:/build/notes"
age "$wt"
cleanup || true
check "a folder that is not ignored stays below a directory named :" exists "$wt/:/build/notes"

finish

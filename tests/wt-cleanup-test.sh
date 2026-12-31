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
    .idea/dataSources.xml
    .idea/dataSources/schema.xml
    .idea/workspace.xml
    .idea/shelf/Changes/shelved.patch
    .idea/httpRequests/a.http
    .idea/runConfigurations/app.xml
    .idea/libraries/own.xml
    ".idea/with space/$newline"
    tools/.idea/modules.xml
    tools/.idea/libraries/Maven__junit.xml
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
    tools/.idea/workspace.xml
    tools/.idea/shelf/Changes/shelved.patch
    tools/.idea/shelf/Changes/module.iml
    tools/.idea/runConfigurations/app.xml
    tools/.idea/dataSources.local.xml
    tools/.idea/libraries/own.xml
    site/.idea/dataSources.local.xml
    tools/dataSources.local.xml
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
check "goes with a line of its own: .idea/" grep -q "^\.idea/ is deleted with the worktree" "$FIXTURES/log"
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

# The .idea/ of the worktree goes, the one of the main checkout is never touched, also when the
# worktree's holds other content, hard links and symlinks into it
# Usage: fingerprint <directory>
fingerprint() { (cd "$1" && find . -printf '%p %y %m %i %s %T@ %l\n' | LC_ALL=C sort && find . -type f -exec sha256sum {} + | LC_ALL=C sort) | sha256sum; }
main="$FIXTURES/ide"
git init -q "$main"
put "$main/.gitignore" $'.idea/\nnode_modules/\ndata/'
put "$main/package.json" '{}'
git -C "$main" add . && git -C "$main" commit -qm initial
for file in workspace.xml misc.xml dataSources.local.xml shelf/a.patch runConfigurations/main.xml node_modules/x build/x; do put "$main/.idea/$file" "of main"; done
age "$main"
new_worktree differing-idea
git -C "$main" branch warmed-up
put "$wt/.idea/workspace.xml" "of the worktree"
put "$wt/.idea/shelf/b.patch" "only here"
ln "$main/.idea/misc.xml" "$wt/.idea/misc.xml"
ln -s "$main/.idea/dataSources.local.xml" "$wt/.idea/dataSources.local.xml"
ln -s "$main/.idea/runConfigurations" "$wt/.idea/runConfigurations"
age "$wt" # changes the date of the hard link, and so of the file of the main checkout
idea_before=$(fingerprint "$main/.idea")
cleanup || true
check "a worktree with only its own .idea/ goes completely" missing "$wt"
check "... and says so before" grep -q "^\.idea/ is deleted with the worktree" "$FIXTURES/log"
check "... and the .idea/ of the main checkout is as before" test "$(fingerprint "$main/.idea")" = "$idea_before"

wt=$(cd "$main" && source "$BIN/lib/common.sh" && create_worktree warmed-up "$main" 2> /dev/null)
put "$wt/.idea/workspace.xml" "opened here"
put "$wt/data/notes.md"
age "$wt"
cleanup || true
check "a worktree made by git wt goes with its .idea/" missing "$wt/.idea"
check "... its other files stay in place" exists "$wt/data/notes.md"
wt=$(cd "$main" && source "$BIN/lib/common.sh" && create_worktree warmed-up "$main" 2> /dev/null) || { git -C "$main" branch warmed-up; wt=$(cd "$main" && source "$BIN/lib/common.sh" && create_worktree warmed-up "$main" 2> /dev/null); }
check "... and git wt brings back both" test -e "$wt/data/notes.md" -a -e "$wt/.idea/misc.xml"
check "the .idea/ of the main checkout is still as before" test "$(fingerprint "$main/.idea")" = "$idea_before"

new_worktree linked-idea
put "$FIXTURES/shared-idea/workspace.xml" "shared"
ln -s "$FIXTURES/shared-idea" "$wt/.idea"
age "$wt"
cleanup || true
check "a symlink named .idea is kept" test -L "$wt/.idea"
check "... and its target is not touched" exists "$FIXTURES/shared-idea/workspace.xml"

for kind in clone bare; do
    new_worktree "idea-holds-$kind"
    put "$wt/.idea/shelf/b.patch"
    if [[ "$kind" == bare ]]; then git init -q --bare "$wt/.idea/repo"; else git init -q "$wt/.idea/repo"; fi
    age "$wt"
    cleanup || true
    check "a worktree with a $kind repository in .idea/ stays" exists "$wt/.git"
    check "... with all of .idea/" exists "$wt/.idea/shelf/b.patch"
done

new_worktree idea-kept
put "$wt/.idea/shelf/b.patch"
echo changed > "$wt/package.json"
age "$wt"
kept_before=$(fingerprint "$wt/.idea")
cleanup || true
check "a worktree that stays keeps its whole .idea/" test "$(fingerprint "$wt/.idea")" = "$kept_before"

new_worktree idea-mount
put "$wt/.idea/a"
( source "$BIN/lib/common.sh"; mounts_at_or_below() { echo "$1/mounted"; }; ! worktree_idea_is_expendable "$wt" ) && status=0 || status=$?
check "an .idea/ with a mount in it does not go" test "$status" -eq 0

new_worktree idea-objects-link
git init -q --bare "$wt/.idea/repo"
mv "$wt/.idea/repo/objects" "$FIXTURES/objects-elsewhere"
ln -s "$FIXTURES/objects-elsewhere" "$wt/.idea/repo/objects"
age "$wt"
cleanup || true
check "a bare repository in .idea/ with linked objects/ keeps the worktree" test "$(git -C "$wt/.idea/repo" rev-parse --is-bare-repository)" = true

# Another checkout whose .idea/ leads into the worktree needs it, so the worktree stays
# Usage: idea_linked_from <name> <checkout> <link below .idea/ or ""> <target, @ for the worktree's .idea/>
idea_linked_from() {
    local link="$2/.idea${3:+/$3}"
    new_worktree "$1"
    for file in a.patch modules.xml sub/b.xml; do put "$wt/.idea/$file" "only here"; done
    [[ ! -e "$2/.idea" ]] || mv "$2/.idea" "$2/idea-before"
    [[ -z "$3" ]] || mkdir -p "$(dirname "$link")"
    ln -s "${4/@/"$wt/.idea"}" "$link"
    age "$wt"
    cleanup --force || true
}
stays_for() { [[ -e "$wt/.git" ]] && grep -qF "$1" "$FIXTURES/log"; }
idea_unlink() { rm -r "$1/.idea"; [[ ! -e "$1/idea-before" ]] || mv "$1/idea-before" "$1/.idea"; }
new_worktree other-checkout
other="$wt"
for from in "$main" "$other"; do
    name=$(basename "$from")
    idea_linked_from "whole-$name" "$from" "" @
    check "the .idea/ of $name as a link into the worktree keeps its content" test "$(cat "$from/.idea/a.patch" "$from/.idea/modules.xml" "$from/.idea/sub/b.xml" 2> /dev/null | grep -c 'only here')" = 3
    check "... and the message names the link" stays_for "the .idea/ of $from leads into it through $from/.idea"
    idea_unlink "$from"
    idea_linked_from "dir-$name" "$from" sub @/sub
    check "... a directory below it" test -e "$from/.idea/sub/b.xml"
    idea_unlink "$from"
    idea_linked_from "file-$name" "$from" x/modules.xml @/modules.xml
    check "... whose link the message names too" stays_for "through $from/.idea/x/modules.xml"
    check "... a single file, which the IDE could write again" test -e "$from/.idea/x/modules.xml"
    idea_unlink "$from"
    ln -s "$FIXTURES/chain-$name/.idea/hop" "$FIXTURES/hop-$name"
    new_worktree "chain-$name"
    put "$wt/.idea/a.patch"
    put "$FIXTURES/far-$name/x"
    ln -s "$FIXTURES/far-$name" "$wt/.idea/hop"
    mv "$from/.idea" "$from/idea-before" 2> /dev/null || true
    mkdir "$from/.idea" && ln -s "$FIXTURES/hop-$name" "$from/.idea/far"
    age "$wt"
    cleanup || true
    check "... a chain that only passes through the worktree" test -e "$from/.idea/far/x"
    idea_unlink "$from"
    # The same content in the main checkout is no reason to take it away from this one
    new_worktree "same-$name"
    for file in vcs.xml sub/c.xml; do put "$main/.idea/$file" same; put "$wt/.idea/$file" same; done
    [[ "$from" == "$main" ]] || mkdir "$from/.idea"
    ln -s "$wt/.idea/vcs.xml" "$from/.idea/own.xml"
    ln -s "$wt/.idea/sub" "$from/.idea/own-sub"
    age "$wt"
    cleanup || true
    check "... files that are the same in the main checkout" test -e "$from/.idea/own.xml" -a -e "$from/.idea/own-sub/c.xml"
    rm "$from/.idea/own.xml" "$from/.idea/own-sub"
    [[ "$from" == "$main" ]] || rmdir "$from/.idea"
    idea_linked_from "tracked-$name" "$from" package.json @/../package.json
    check "... a tracked file outside .idea/" test -e "$from/.idea/package.json" -a -e "$wt/.git"
    idea_unlink "$from"
done
idea_linked_from loop "$main" loop "$main/.idea/loop"
check "a link of the main checkout that cannot be followed keeps the worktree" stays_for "cannot tell"
idea_unlink "$main"
idea_linked_from elsewhere "$main" shared "$FIXTURES/shared-idea"
check "a link of the main checkout to some other place does not" missing "$wt"
idea_unlink "$main"

git -C "$main" config core.bare true
idea_linked_from bare-with-checkout "$main" "" @
check "a main checkout called bare is looked at too" stays_for "the .idea/ of $main leads into it"
idea_unlink "$main"
git -C "$main" config core.bare false

odd="$FIXTURES/odd"$'\n'
git -C "$main" worktree add -q "$odd" -b odd
idea_linked_from into-odd "$odd" sub @/sub
check "a worktree whose path ends with a newline is looked at too" stays_for "the .idea/ of $FIXTURES/odd"
git -C "$main" worktree remove --force "$odd"

for state in missing locked; do
    git -C "$main" worktree add -q "$FIXTURES/$state" -b "$state"
    [[ "$state" == missing ]] || git -C "$main" worktree lock "$FIXTURES/$state"
    mv "$FIXTURES/$state" "$FIXTURES/away"
    idea_linked_from "beside-$state" "$FIXTURES/away" "" @
    check "a registered worktree that is away ($state) keeps the others" stays_for "the registered checkout $FIXTURES/$state is missing"
    check "... and is not forgotten" grep -qxF "worktree $FIXTURES/$state" <(git -C "$main" worktree list --porcelain)
    picked=$(($(git -C "$main" worktree list --porcelain | grep '^worktree ' | grep -nxF "worktree $wt" | cut -d: -f1) - 1)) || true
    (cd "$main" && printf '%s\ny\ny\n' "$picked" | git-worktree-cleanup -i) > "$FIXTURES/log" 2>&1 || true
    check "... nor when the worktree is picked from the list" stays_for "the registered checkout $FIXTURES/$state is missing"
    rm "$FIXTURES/away/.idea"
    mv "$FIXTURES/away" "$FIXTURES/$state"
    git -C "$main" worktree unlock "$FIXTURES/$state" 2> /dev/null || true
    cleanup || true
    check "... until it is back" missing "$wt"
done

# What git wt makes: every worktree links the directories of the main checkout's .idea/
ordinary="$FIXTURES/ordinary"
git init -q "$ordinary"
put "$ordinary/.gitignore" $'.idea/\n.worktrees/'
git -C "$ordinary" add . && git -C "$ordinary" commit -qm initial
put "$ordinary/.idea/runConfigurations/a.xml"
put "$ordinary/.idea/misc.xml"
for name in one two three; do
    git -C "$ordinary" branch "$name"
    (cd "$ordinary" && source "$BIN/lib/common.sh" && create_worktree "$name" "$ordinary") > /dev/null 2>&1
done
for name in one two three; do
    wt="$ordinary/.worktrees/$name"
    put "$wt/.idea/workspace.xml" "$name"
    age "$wt"
    cleanup || true
    check "with several git wt worktrees $name still goes" missing "$wt"
done
check "... and the main checkout keeps its .idea/" exists "$ordinary/.idea/runConfigurations/a.xml"

# Answer a question only once something happened that could happen while it waits
# Usage: while_waiting <directory> <text of the question> <answers> <command...>
while_waiting() {
    local directory="$1" question="$2" answers="$3"
    shift 3
    : > "$FIXTURES/log"
    (cd "$directory" && {
        for _ in {1..200}; do ! grep -qF "$question" "$FIXTURES/log" || break; sleep 0.1; done
        "$@"
        printf '%b' "$answers"
    } | git-worktree-cleanup) > "$FIXTURES/log" 2>&1 || true
}
new_worktree link-while-asked
put "$wt/.idea/a.patch"
age "$wt"
mv "$main/.idea" "$main/idea-before"
while_waiting "$wt" "Remove this worktree?" 'y\ny\ny\n' ln -s "$wt/.idea" "$main/.idea"
check "a link that appears while the question waits keeps the worktree" stays_for "the .idea/ of $main leads into it"
idea_unlink "$main"

orphan="$main/.worktrees/orphan"
orphan_other="$main/.worktrees/orphan-other"
put "$orphan/.idea/a.patch"
put "$orphan_other/a"
mv "$main/.idea" "$main/idea-before"
ln -s "$orphan/.idea" "$main/.idea"
(cd "$main" && printf 'y\n' | git-worktree-cleanup) > "$FIXTURES/log" 2>&1 || true
check "an orphaned directory the main checkout links into stays" exists "$orphan/.idea/a.patch"
check "... and the reason is printed" grep -qF "$orphan: the .idea/ of $main leads into it" "$FIXTURES/log"
check "... the other orphaned directory goes" missing "$orphan_other"
idea_unlink "$main"
mv "$main/.idea" "$main/idea-before"
while_waiting "$main" "Remove all orphaned directories?" 'y\n' ln -s "$orphan/.idea" "$main/.idea"
check "... also when the link appears while the question waits" exists "$orphan/.idea/a.patch"
idea_unlink "$main"
(cd "$main" && printf 'y\n' | git-worktree-cleanup) > "$FIXTURES/log" 2>&1 || true
check "... and without the link it goes" missing "$orphan"

# Checkouts that are no linked worktree, though git worktree list does not name them as the main one
main_before="$main"
separate="$FIXTURES/separate"
git init -q --separate-git-dir "$FIXTURES/separate-git" "$separate"
put "$separate/readme" && git -C "$separate" add . && git -C "$separate" commit -qm initial
git init -q "$FIXTURES/with-submodule"
git -C "$FIXTURES/with-submodule" submodule --quiet add "$FIXTURES/library" library
for wt in "$separate" "$FIXTURES/with-submodule/library"; do
    put "$wt/.idea/shelf/a.patch"
    age "$wt"
    cleanup --force && status=0 || status=$?
    check "$(basename "$wt"): not taken for a linked worktree" grep -q "is not a linked worktree" "$FIXTURES/log"
    check "... nothing else is announced" test "$status $(wc -l < "$FIXTURES/log")" = "1 1"
done
git -C "$separate" worktree add -q "$FIXTURES/of-separate" -b of-separate
wt="$FIXTURES/of-separate"
put "$wt/.idea/a.patch"
age "$wt"
cleanup || true
check "with a main checkout that cannot be found a worktree stays" stays_for "does not know where the main checkout"
main="$main_before"

git -C "$main" add -f .idea/misc.xml && git -C "$main" commit -qm "track a part of .idea"
new_worktree idea-tracked
echo changed > "$wt/.idea/misc.xml"
put "$wt/.idea/workspace.xml" "of the worktree"
age "$wt"
cleanup || true
check "a changed tracked file in .idea/ keeps the worktree" exists "$wt/.git"
check "... with the ignored files beside it" exists "$wt/.idea/workspace.xml"
git -C "$wt" checkout -q .idea/misc.xml
age "$wt"
cleanup || true
check "without the change it goes" missing "$wt"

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

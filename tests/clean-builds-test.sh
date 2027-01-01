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

session="$FIXTURES/session"
new_repo "$session"
put "$session/dist/file"
age "$session"
put "$HOME/.claude/projects/${session//[^a-zA-Z0-9]/-}/1.jsonl" "{\"timestamp\":\"$(date -u +%FT%TZ)\"}"
printf '#!/bin/bash\n[[ "$*" != -u ]] || exit 2\nexec /usr/bin/sort "$@"\n' > "$FIXTURES/stubs/sort"
chmod +x "$FIXTURES/stubs/sort"
(cd "$session" && git-worktree-clean-builds --apply) > /dev/null 2>&1 || true
rm "$FIXTURES/stubs/sort"
check "stays: a folder of a checkout whose sessions could not be looked up" exists "$session/dist"

# What happens between the search and the delete: a du that does it, called for each folder
# Usage: changed_meanwhile <name> <shell command run in the checkout>
changed_meanwhile() {
    meanwhile="$FIXTURES/$1"
    new_repo "$meanwhile"
    put "$meanwhile/tools/readme.txt"
    git -C "$meanwhile" add . && git -C "$meanwhile" commit -qm tools
    put "$meanwhile/node_modules/file"
    age "$meanwhile"
    printf '#!/bin/bash\n(cd "%s" && %s) > /dev/null\nexec /usr/bin/du "$@"\n' "$meanwhile" "$2" > "$FIXTURES/stubs/du"
    chmod +x "$FIXTURES/stubs/du"
    (cd "$meanwhile" && git-worktree-clean-builds --apply) > "$FIXTURES/log" 2>&1 || true
    rm "$FIXTURES/stubs/du"
    [[ -e "$meanwhile/node_modules/file" ]]
}
check "stays: a folder in which a clone was made meanwhile" changed_meanwhile clone-meanwhile "git init -q node_modules/clone"
check "stays: a folder of a checkout somebody edited meanwhile" changed_meanwhile edited-meanwhile "echo new > tools/readme.txt"
check "stays: a folder that git does not ignore any more" changed_meanwhile unignored-meanwhile "echo > .gitignore; touch -d '-40 days' .gitignore"
cp "$FIXTURES/stubs/cc-session-tools" "$FIXTURES/no-sessions"
check "stays: a folder of a checkout a session started in meanwhile" changed_meanwhile session-meanwhile \
    "sleep 6; printf '#!/bin/sh\necho \"[{\\\\\"cwd\\\\\": \\\\\"$FIXTURES/session-meanwhile\\\\\"}]\"\n' > $FIXTURES/stubs/cc-session-tools"
check "... because of the session" grep -q "a running Claude Code session works in it" "$FIXTURES/log"
cp "$FIXTURES/no-sessions" "$FIXTURES/stubs/cc-session-tools"

# Without a usable answer about running sessions nothing goes; an empty list is one
answer="$FIXTURES/answer"
new_repo "$answer"
# Usage: clean_with_answer <exit status> <output of cc-session-tools>
clean_with_answer() {
    printf '%s' "$2" > "$FIXTURES/answer-text"
    printf '#!/bin/sh\ncat "%s"\nexit %s\n' "$FIXTURES/answer-text" "$1" > "$FIXTURES/stubs/cc-session-tools"
    put "$answer/dist/file"
    age "$answer"
    (cd "$answer" && git-worktree-clean-builds --apply) > "$FIXTURES/log" 2>&1 && status=0 || status=$?
}
for text in "" $'\n' "no json" '[{"cwd": ' '{}' 'null' '[] []' '[1]'; do
    clean_with_answer 0 "$text"
    check "stays, and the run fails: cc-session-tools prints $(printf '%q' "$text")" test "$status" -ne 0 -a -e "$answer/dist/file"
done
clean_with_answer 1 "[]"
check "stays, and the run fails: cc-session-tools fails" test "$status" -ne 0 -a -e "$answer/dist/file"
clean_with_answer 0 "[]"
check "goes: cc-session-tools prints an empty list" test "$status" -eq 0 -a ! -e "$answer/dist"
cp "$FIXTURES/no-sessions" "$FIXTURES/stubs/cc-session-tools"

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

# .idea/ is nobody's build output, also when folders in it have such a name and a build file beside
ide="$FIXTURES/ide"
new_repo "$ide"
printf 'node_modules/\ndist/\nbuild/\n.gradle/\n.venv/\n.idea/*\n!.idea/package.json\n' > "$ide/.gitignore"
put "$ide/.idea/package.json" '{}'
git -C "$ide" add . && git -C "$ide" commit -qm ide
git -C "$ide" worktree add -q "$FIXTURES/ide-wt" -b ide-wt
for checkout in "$ide" "$FIXTURES/ide-wt"; do
    for file in workspace.xml shelf/a.patch build/a dist/a node_modules/a .gradle/a .venv/a; do put "$checkout/.idea/$file"; done
    put "$checkout/dist/a"
done
age "$ide" "$FIXTURES/ide-wt"
idea_state() { find "$ide/.idea" "$FIXTURES/ide-wt/.idea" -printf '%p %y %i %s %T@\n' | LC_ALL=C sort; }
idea_before=$(idea_state)
(cd "$ide" && git-worktree-clean-builds --all-worktrees --apply) > /dev/null 2>&1
check "goes: the dist beside .idea/" test ! -e "$ide/dist" -a ! -e "$FIXTURES/ide-wt/dist"
check "stays as it is: .idea/ of the main checkout and of a worktree" test "$(idea_state)" = "$idea_before"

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

#!/usr/bin/env bash
#
# Sourced by the *-test.sh files: throwaway repositories in a new /tmp directory, with their own
# HOME and git config, and the commands of this checkout first in PATH.
# GITCONFIG_BIN runs the tests against another bin/, e.g. that of an older checkout.
#

set -euo pipefail

BIN="${GITCONFIG_BIN:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../bin" && pwd)}"

# Run from a hook or git rebase --exec, git would point every call below at the real repository
while IFS= read -r variable; do
    unset "$variable"
done < <(git rev-parse --local-env-vars)
unset CLAUDE_CODE_SESSION_ID CLAUDE_CONFIG_DIR

FIXTURES=$(mktemp -d /tmp/gitconfig-test.XXXXXX)
trap 'chmod -R u+rwX "${FIXTURES:?}"; rm -rf -- "${FIXTURES:?}"' EXIT
export HOME="$FIXTURES/home" PATH="$FIXTURES/stubs:$BIN:$PATH"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$FIXTURES/stubs"
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch master
git config --global alias.get-main-branch '!echo master'
printf '#!/bin/sh\necho "[]"\n' > "$FIXTURES/stubs/cc-session-tools"
chmod +x "$FIXTURES/stubs/cc-session-tools"

# Commits and reflog entries of a checkout nobody touched for 40 days
GIT_COMMITTER_DATE="$(date -d '-40 days' +%FT%T)"
export GIT_COMMITTER_DATE GIT_AUTHOR_DATE="$GIT_COMMITTER_DATE"

# Make everything below a directory 40 days old, symlinks and git's own files included
age() { find "$@" -exec touch -h -d '-40 days' {} +; }

# Write a file with some content, and its directory
# Usage: put <path> [content]
put() { mkdir -p -- "$(dirname -- "$1")" && printf '%s\n' "${2:-content}" > "$1"; }

FAILED=0
ok() { printf 'ok    %s\n' "$1"; }
fail() {
    printf 'FAIL  %s\n' "$1"
    FAILED=$((FAILED + 1))
}

# Usage: check <what> <command...>
check() {
    local what="$1"
    shift
    if "$@"; then ok "$what"; else fail "$what"; fi
}
exists() { [[ -e "$1" || -L "$1" ]]; }
missing() { ! exists "$1"; }

finish() {
    [[ "$FAILED" -eq 0 ]] || { echo "$FAILED check(s) failed" >&2; exit 1; }
}

#!/usr/bin/env bash
#
# Common functions for git-* scripts
#
# Usage: source this file at the top of your script
#   SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
#   source "${SCRIPT_DIR}/lib/common.sh"
#

# Strict mode - applied when sourced
set -euo pipefail

#
# Colors
#

readonly COLOR_RED='\033[31m'
readonly COLOR_GREEN='\033[32m'
readonly COLOR_YELLOW='\033[33m'
readonly COLOR_PURPLE='\033[35m'
readonly COLOR_BOLD='\033[1m'
readonly COLOR_DIM='\033[2m'
readonly COLOR_RESET='\033[0m'

print_red()    { echo -e "${COLOR_RED}$*${COLOR_RESET}"; }
print_green()  { echo -e "${COLOR_GREEN}$*${COLOR_RESET}"; }
print_yellow() { echo -e "${COLOR_YELLOW}$*${COLOR_RESET}"; }
print_purple() { echo -e "${COLOR_PURPLE}$*${COLOR_RESET}"; }
print_bold()   { echo -e "${COLOR_BOLD}$*${COLOR_RESET}"; }
print_dim()    { echo -e "${COLOR_DIM}$*${COLOR_RESET}"; }

#
# Error handling
#

# Print error message to stderr and exit
# Usage: die "message" [exit_code]
die() {
    echo -e "${COLOR_RED}Error: $1${COLOR_RESET}" >&2
    exit "${2:-1}"
}

# Print warning message to stderr (does not exit)
# Usage: warn "message"
warn() {
    echo -e "${COLOR_YELLOW}Warning: $1${COLOR_RESET}" >&2
}

#
# Destructive operations
#

# Print the mount points at or below a directory (resolved), one per line.
# Reads /proc/self/mountinfo and decodes its octal escapes. Returns non-zero
# when the directory cannot be resolved or the mount table cannot be read, so
# callers treat "unknown" like "has a mount" and refuse.
# Usage: mounts_at_or_below <dir>
mounts_at_or_below() {
    local root target
    root=$(realpath -e -- "$1") || return 1
    [[ -r /proc/self/mountinfo ]] || return 1
    while IFS=' ' read -r _ _ _ _ target _; do
        target="${target//\\040/ }"
        target="${target//\\011/$'\t'}"
        target="${target//\\012/$'\n'}"
        target="${target//\\134/\\}"
        if [[ "$target" == "$root" || "$target" == "${root}/"* ]]; then
            printf '%s\n' "$target"
        fi
    done < /proc/self/mountinfo
}

# Die unless nothing is mounted at or below a directory, so no recursive delete
# (rm or git worktree remove --force) ever reaches into another file system
# Usage: require_no_mounts <dir> <what is about to happen>
require_no_mounts() {
    local dir="$1" action="$2" mounts
    mounts=$(mounts_at_or_below "$dir") || die "Cannot check $dir for mount points; refusing to ${action}"
    if [[ -n "$mounts" ]]; then
        # printf, not die's echo -e, so backslashes in mount paths print as they are
        local mount
        while IFS= read -r mount; do
            printf '  %s\n' "$mount" >&2
        done <<< "$mounts"
        die "Refusing to ${action}: something is mounted at or inside it (listed above), unmount it first"
    fi
}

# Recursively delete a directory that must lie strictly inside an allowed parent.
# This is the only place where these scripts run `rm -rf`. Every guard dies
# instead of warning, so a bad path stops the whole script.
#
# Refuses when the path is empty, relative, contains a newline, is a symlink
# (trailing slashes are stripped first, so "link/" is refused too), does not
# exist, resolves outside of (or to) the resolved allowed parent, is /, $HOME, or
# one of the extra protected paths, or is an ancestor of any of them.
# Also refuses when the directory is a mount point (its device differs from its
# parent's) or anything is mounted inside it. rm runs from the resolved parent on
# the bare name and with --one-file-system as a second line of defence.
# Under DRY_RUN=true the guards still run, but nothing is deleted.
#
# Usage: safe_rm_rf <path> <allowed_parent> [protected_path...]
safe_rm_rf() {
    [[ $# -ge 2 ]] || die "safe_rm_rf: expected <path> <allowed_parent>"
    local path="$1"
    local allowed_parent="$2"
    shift 2

    [[ -n "$path" ]] || die "safe_rm_rf: refusing an empty path"
    [[ -n "$allowed_parent" ]] || die "safe_rm_rf: refusing an empty allowed parent"
    [[ "$path" != *$'\n'* && "$allowed_parent" != *$'\n'* ]] || die "safe_rm_rf: refusing a path with a newline"
    [[ "$path" == /* ]] || die "safe_rm_rf: refusing a relative path: $path"
    [[ "$allowed_parent" == /* ]] || die "safe_rm_rf: refusing a relative allowed parent: $allowed_parent"

    # Strip trailing slashes: [[ -L "link/" ]] tests the link's target, not the link
    path="${path%"${path##*[!/]}"}"
    [[ -n "$path" ]] || die "safe_rm_rf: refusing /"
    [[ ! -L "$path" ]] || die "safe_rm_rf: refusing a symlink: $path"

    local resolved parent_resolved
    resolved=$(realpath -e -- "$path") || die "safe_rm_rf: path does not exist: $path"
    parent_resolved=$(realpath -e -- "$allowed_parent") || die "safe_rm_rf: allowed parent does not exist: $allowed_parent"
    [[ -d "$resolved" ]] || die "safe_rm_rf: not a directory: $path"
    [[ "$parent_resolved" != "/" ]] || die "safe_rm_rf: refusing / as the allowed parent"

    [[ "$resolved" == "${parent_resolved}/"* ]] || die "safe_rm_rf: refusing $path, it is not strictly inside $allowed_parent"

    local protected protected_resolved
    for protected in / "$HOME" "$allowed_parent" "$@"; do
        [[ -n "$protected" ]] || continue
        protected_resolved=$(realpath -m -- "$protected")
        [[ "$resolved" != "$protected_resolved" ]] || die "safe_rm_rf: refusing protected path: $path"
        [[ "$protected_resolved" != "${resolved}/"* ]] || die "safe_rm_rf: refusing $path, it contains protected path $protected"
    done

    local resolved_parent resolved_name
    resolved_parent=$(dirname -- "$resolved")
    resolved_name=$(basename -- "$resolved")
    [[ -n "$resolved_name" && "$resolved_name" != "." && "$resolved_name" != ".." ]] || die "safe_rm_rf: refusing $path"

    # Both checks are needed: a FUSE or other-device mount changes %d, a same-fs
    # bind mount keeps it and only shows up in mountinfo. (On btrfs a subvolume
    # also changes %d and is refused, which fails safe.)
    local dev parent_dev
    dev=$(stat -c '%d' -- "$resolved") || die "safe_rm_rf: cannot stat $path"
    parent_dev=$(stat -c '%d' -- "$resolved_parent") || die "safe_rm_rf: cannot stat the parent of $path"
    [[ "$dev" == "$parent_dev" ]] || die "safe_rm_rf: refusing $path, it is a mount point"
    require_no_mounts "$resolved" "delete $path"

    if [[ "${DRY_RUN:-false}" == true ]]; then
        print_dim "dry-run: rm -rf $resolved" >&2
        return 0
    fi
    (cd -- "$resolved_parent" && [[ ! -L "$resolved_name" ]] && rm -rf --one-file-system -- "./${resolved_name}") \
        || die "safe_rm_rf: failed to delete $resolved"
}

# Run a command that changes files or refs, or under DRY_RUN=true only print it
# Usage: mutate <command> [args...]
mutate() {
    if [[ "${DRY_RUN:-false}" == true ]]; then
        print_dim "dry-run: $(printf '%q ' "$@")" >&2
        return 0
    fi
    "$@"
}

#
# Temp files
#

# Temp files made with make_temp_file and the (sub)shell that owns each. Every
# (sub)shell removes its own on exit, whatever the exit path (die, Ctrl+C, error).
# Temp dirs that hold kept files (.worktree-keep.*, .worktree-restore.*) are made
# with mktemp -d directly and never registered: they must survive a failure.
_TEMP_FILES=()
_TEMP_FILE_OWNERS=()

_remove_own_temp_files() {
    local i
    for i in "${!_TEMP_FILES[@]}"; do
        if [[ "${_TEMP_FILE_OWNERS[$i]}" == "$BASHPID" ]]; then
            rm -f -- "${_TEMP_FILES[$i]}"
        fi
    done
    return 0
}

# Create a temp file, register it for removal on exit, and store its path in the
# named variable. Call it directly, never inside $(...): the file belongs to the
# shell that registers it, and a command substitution would remove it at once.
# Usage: make_temp_file <variable_name>
make_temp_file() {
    local __make_temp_file_path
    __make_temp_file_path=$(mktemp) || return 1
    _TEMP_FILES+=("$__make_temp_file_path")
    _TEMP_FILE_OWNERS+=("$BASHPID")
    trap _remove_own_temp_files EXIT
    printf -v "$1" '%s' "$__make_temp_file_path"
}

#
# Git repository checks
#

# Exit with error if not in a git repository
require_git_repo() {
    if ! git rev-parse --git-dir >/dev/null 2>&1; then
        die "Not in a git repository"
    fi
}

# Exit with error if there are no commits
require_commits() {
    if ! git rev-parse HEAD >/dev/null 2>&1; then
        die "No commits found in repository"
    fi
}

# Exit with error if working tree has uncommitted changes
require_clean_worktree() {
    if ! git diff --quiet 2>/dev/null || ! git diff --cached --quiet 2>/dev/null; then
        die "Working tree has uncommitted changes"
    fi
}

# Check if working tree is clean (no uncommitted changes)
# Returns 0 if clean, 1 if dirty
is_worktree_clean() {
    git diff --quiet 2>/dev/null && git diff --cached --quiet 2>/dev/null
}

#
# Git branch helpers
#

# Get the current branch name, even during rebase
get_current_branch() {
    # Check if we're in a rebase
    local git_dir
    git_dir=$(git rev-parse --git-dir)

    for location in rebase-merge rebase-apply; do
        local path="${git_dir}/${location}"
        if [[ -d "$path" ]]; then
            local revision
            revision=$(<"${path}/head-name")
            echo "${revision##refs/heads/}"
            return 0
        fi
    done

    git rev-parse --abbrev-ref HEAD
}

# Get the main branch name (master or main)
get_main_branch() {
    git get-main-branch
}

# Check if branch is main/master
# Usage: is_main_branch "branch_name"
is_main_branch() {
    local branch="$1"
    [[ "$branch" =~ ^(master|main)$ ]]
}

# Check if branch is merged into another branch (all commits reachable from target)
# This is the standard git definition: branch is an ancestor of target
# Usage: is_branch_merged "branch" ["target_branch"]  (default target: main branch)
is_branch_merged() {
    local branch="$1"
    local target="${2:-$(get_main_branch)}"
    git merge-base --is-ancestor "$branch" "$target" 2>/dev/null
}

# Check if branch has zero commits ahead of target
# The branch pointer sits on a commit that is directly on target's history
# Usage: is_branch_no_changes "branch" ["target_branch"]
is_branch_no_changes() {
    local branch="$1"
    local target="${2:-$(get_main_branch)}"
    local ahead
    ahead=$(git rev-list --count "${target}..${branch}" 2>/dev/null || echo 0)
    [[ "$ahead" -eq 0 ]]
}

# Check if branch had its own work that was merged into target
# True when branch is merged AND its tip is on a side branch (not on target's first-parent line)
# Usage: is_branch_merged_with_changes "branch" ["target_branch"] ["mainline_commits_file"]
# The optional mainline_commits_file is a file with first-parent commit hashes for bulk use
is_branch_merged_with_changes() {
    local branch="$1"
    local target="${2:-$(get_main_branch)}"
    local mainline_file="${3:-}"

    # Must be merged first
    is_branch_merged "$branch" "$target" || return 1

    # Must not be on target's first-parent line
    local tip
    tip=$(git rev-parse "$branch" 2>/dev/null) || return 1

    if [[ -n "$mainline_file" ]]; then
        # Use precomputed file for performance
        ! grep -qFx "$tip" "$mainline_file"
    else
        ! git log --first-parent --format='%H' "$target" | grep -qFm1 "$tip"
    fi
}

# Output first-parent commit hashes of a branch, one per line
# Use to precompute mainline commits for bulk is_branch_merged_with_changes calls
# Usage: mainline_file=$(mktemp); get_mainline_commits "main" > "$mainline_file"
get_mainline_commits() {
    local target="${1:-$(get_main_branch)}"
    git log --first-parent --format='%H' "$target"
}

# Check if branch has an upstream tracking branch
# Usage: has_upstream ["branch_name"]
has_upstream() {
    local branch="${1:-HEAD}"
    git rev-parse --abbrev-ref "${branch}"'@{u}' >/dev/null 2>&1
}

# Get the remote name for a branch
# Usage: get_branch_remote "branch_name"
get_branch_remote() {
    local branch="$1"
    git config "branch.${branch}.remote"
}

# Get the remote branch name for a local branch
# Usage: get_branch_upstream "branch_name"
get_branch_upstream() {
    local branch="$1"
    git config "branch.${branch}.merge" | sed 's|refs/heads/||'
}

#
# Progress tracking (for parallel operations)
#

# Initialize a progress counter file
# Usage: progress_file=$(init_progress_counter)
init_progress_counter() {
    local progress_file
    progress_file=$(mktemp)
    echo "0" > "$progress_file"
    echo "$progress_file"
}

# Atomically increment progress counter and return new value
# Usage: current=$(increment_progress_counter "$progress_file")
increment_progress_counter() {
    local progress_file="$1"
    flock "$progress_file" bash -c "
        n=\$(cat '$progress_file' 2>/dev/null || echo 0)
        echo \$((n + 1)) > '$progress_file'
        cat '$progress_file'
    "
}

#
# Input validation
#

# Check if a value is a valid integer
# Usage: is_integer "value"
is_integer() {
    local value="$1"
    [[ "$value" =~ ^[0-9]+$ ]]
}

# Check if a value is in a numeric range
# Usage: is_in_range "value" "min" "max"
is_in_range() {
    local value="$1"
    local min="$2"
    local max="$3"
    is_integer "$value" && (( value >= min && value <= max ))
}

#
# JSON helpers (requires jq)
#

# Safely extract a field from JSON
# Usage: json_field "$json" ".field"
json_field() {
    local json="$1"
    local field="$2"
    echo "$json" | jq -r "$field"
}

# URL encode a string
# Usage: url_encode "path/with spaces"
url_encode() {
    printf '%s' "$1" | jq -sRr @uri
}

#
# Worktree helpers
#

# Sanitize a string for use as a directory name
# Only allows alphanumeric chars and dashes, collapses repeats, trims edges
# Usage: sanitize_worktree_dirname "fp/ENG-123-some-feature"
# Returns: "fp-ENG-123-some-feature"
sanitize_worktree_dirname() {
    local text="$1"

    echo "$text" \
        | sed 's/[^a-zA-Z0-9-]/-/g' \
        | sed 's/-\+/-/g' \
        | sed 's/^-//' \
        | sed 's/-$//'
}

# Get the main repository root (works from worktrees too)
# Usage: get_main_repo_root
# Returns: /path/to/main/repo (not the worktree path)
get_main_repo_root() {
    # First worktree listed is always the main repository
    # Note: avoid 'head -1' in pipeline - causes SIGPIPE with pipefail on large output
    local line
    read -r line < <(git worktree list --porcelain)
    echo "${line#worktree }"
}

# Get the legacy worktrees directory path (old convention: sibling dir with -worktrees suffix)
# Usage: get_legacy_worktrees_dir [git_root_dir]
# Returns: /path/to/project/../project-worktrees
get_legacy_worktrees_dir() {
    local git_root="${1:-$(get_main_repo_root)}"
    local project_basename
    local parent_dir

    project_basename=$(basename "$git_root")
    parent_dir=$(dirname "$git_root")

    echo "${parent_dir}/${project_basename}-worktrees"
}

# Get the worktrees directory path for a git repository
# Usage: get_worktrees_dir [git_root_dir]
# Returns: /path/to/project/.worktrees
# Note: existing worktrees at the legacy path are found via git worktree list,
# this function only determines where NEW worktrees are created
get_worktrees_dir() {
    local git_root="${1:-$(get_main_repo_root)}"
    echo "${git_root}/.worktrees"
}

# Get list of all branches currently checked out in worktrees
# Usage: get_worktree_branches
# Returns one branch name per line (excludes detached HEAD worktrees)
get_worktree_branches() {
    git worktree list --porcelain | grep '^branch refs/heads/' | sed 's|^branch refs/heads/||'
}

# Print when a checkout (the main one or a linked worktree) was last touched
# through git, as epoch seconds: the newest of its HEAD commit's committer date,
# its newest HEAD reflog entry, its index mtime, and the newest mtime among its
# non-ignored files (tracked and untracked, symlinks not followed). Claude session
# activity is not included, see claude_last_activity_for_path. Returns non-zero
# when any of them cannot be read (no HEAD commit included); callers must treat
# that as touched just now. Writes nothing: git status would refresh the index
# and so move its mtime, this runs with GIT_OPTIONAL_LOCKS=0 and no status.
# Usage: checkout_last_touched <checkout_dir>
checkout_last_touched() {
    local dir="$1" newest=0 value index_file reflog files_file
    [[ -d "$dir" ]] || return 1

    value=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" log -1 --format=%ct HEAD 2>/dev/null) || return 1
    [[ "$value" =~ ^[0-9]+$ ]] || return 1
    newest=$value

    # %gd with --date=unix is "HEAD@{<epoch>}", the time of the reflog entry itself
    reflog=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" reflog -1 --date=unix --format=%gd HEAD 2>/dev/null) || return 1
    if [[ -n "$reflog" ]]; then
        value="${reflog##*@\{}"
        value="${value%\}}"
        [[ "$value" =~ ^[0-9]+$ ]] || return 1
        if (( value > newest )); then newest=$value; fi
    fi

    index_file=$(git -C "$dir" rev-parse --path-format=absolute --git-path index 2>/dev/null) || return 1
    if [[ -e "$index_file" ]]; then
        value=$(stat -c '%Y' -- "$index_file") || return 1
        if (( value > newest )); then newest=$value; fi
    fi

    local errors_file
    make_temp_file files_file || return 1
    make_temp_file errors_file || return 1
    # git ls-files exits 0 when it cannot read a .gitignore or a directory and only
    # warns, so anything it prints to stderr counts as a failure
    LC_ALL=C GIT_OPTIONAL_LOCKS=0 git -C "$dir" ls-files -z --cached --others --exclude-standard > "$files_file" 2> "$errors_file" || return 1
    [[ ! -s "$errors_file" ]] || return 1
    # A tracked file deleted from the work tree (or below a deleted or replaced
    # directory) has nothing to stat: stat reports it, goes on with the rest and
    # exits non-zero, which xargs reports as 123. Those are the only errors allowed; any
    # other (permission denied, a killed stat, ...) is a read failure.
    value=$({ (cd -- "$dir" && LC_ALL=C xargs -0 -r stat -c '%Y' -- < "$files_file") 2> "$errors_file" || [[ $? -eq 123 ]]; } \
        | awk 'BEGIN { max = 0 } { if ($1 > max) max = $1 } END { print max }') || return 1
    [[ "$value" =~ ^[0-9]+$ ]] || return 1
    if grep -q -v -E ': (No such file or directory|Not a directory)$' "$errors_file"; then
        return 1
    fi
    if (( value > newest )); then newest=$value; fi

    echo "$newest"
}

#
# Repository discovery
#

# Recursive helper for find_git_repos - not meant to be called directly
# DFS traversal that stops at git repositories (doesn't descend into them)
# Never follows symlinks: a link back to an ancestor would make the walk endless
_find_git_repos_recurse() {
    local dir="$1"

    # If this is a git repo, print and stop recursing
    if [[ -d "$dir/.git" ]]; then
        printf '%s\n' "$dir"
        return
    fi

    # A .git file marks a linked worktree or a submodule checkout: synced through its main repo, so skip it whole
    [[ -e "$dir/.git" ]] && return

    local entry

    # Non-hidden, hidden (.x) and ..x subdirectories; the || continue keeps set -e quiet when a glob does not match
    for entry in "$dir"/*/ "$dir"/.[!.]*/ "$dir"/..?*/; do
        entry="${entry%/}"
        [[ -d "$entry" && ! -L "$entry" ]] || continue
        _find_git_repos_recurse "$entry"
    done
}

# Find all git repositories under a directory
# Outputs absolute paths, one per line, sorted
# Does not descend into directories that are already git repositories, nor into symlinked
# directories, linked worktrees or submodule checkouts
# Usage: find_git_repos [directory]
find_git_repos() {
    local dir="${1:-.}"
    local start_dir
    start_dir=$(cd "$dir" && pwd)

    _find_git_repos_recurse "$start_dir" | sort
}

# Find existing worktree path for a branch
# Usage: find_worktree_for_branch "branch-name"
# Returns the path if found, exits with 1 otherwise
find_worktree_for_branch() {
    local branch="$1"
    local worktree_path=""

    while IFS= read -r line; do
        if [[ "$line" =~ ^worktree\ (.+)$ ]]; then
            worktree_path="${BASH_REMATCH[1]}"
        elif [[ "$line" =~ ^branch\ refs/heads/(.+)$ ]]; then
            if [[ "${BASH_REMATCH[1]}" == "$branch" ]]; then
                echo "$worktree_path"
                return 0
            fi
        fi
    done < <(git worktree list --porcelain)

    return 1
}

# JetBrains IDE config directories - subdirs are symlinked, files are copied
readonly JETBRAINS_CONFIG_DIRS=(.idea)

# Files/dirs inside JetBrains config dirs to skip (IDE regenerates or personal state)
readonly JETBRAINS_SKIP_ENTRIES=(workspace.xml shelf)

# Build artifact directories excluded from worktree warmup
readonly WARMUP_EXCLUDE_DIRS=(target node_modules build dist .gradle .next .nx vendor __pycache__ .mypy_cache .pytest_cache .tox .venv venv)

# Warm up a new worktree by copying gitignored files from the main repo
# JetBrains config dirs get special handling: subdirs are symlinked, files are copied
# Build artifact directories are skipped
# Usage: warmup_worktree <worktree_path> <git_root>
warmup_worktree() {
    local worktree_path="$1"
    local git_root="$2"

    # Build grep pattern for excluding build artifact directories and the worktrees dir itself
    # Never copy an archived-worktree marker into a new worktree
    local exclude_pattern="(^|/)\.worktrees/|(^|/)\.worktree-archived\$"
    local dir
    for dir in "${WARMUP_EXCLUDE_DIRS[@]}"; do
        exclude_pattern="${exclude_pattern}|(^|/)${dir}/"
    done

    # Get all gitignored files, excluding build artifacts
    local -a ignored_files=()
    while IFS= read -r file; do
        ignored_files+=("$file")
    done < <(git -C "$git_root" ls-files --others --ignored --exclude-standard 2>/dev/null | grep -Ev "$exclude_pattern" || true)

    [[ ${#ignored_files[@]} -gt 0 ]] || return 0

    # Process JetBrains config dirs with special handling
    local jetbrains_dir
    for jetbrains_dir in "${JETBRAINS_CONFIG_DIRS[@]}"; do
        [[ -d "${git_root}/${jetbrains_dir}" ]] || continue

        # Ensure the target .idea/ dir exists
        mkdir -p "${worktree_path}/${jetbrains_dir}"

        # Find subdirectories to symlink (unique top-level dirs inside .idea/)
        local -a symlinked_dirs=()
        local subdir
        while IFS= read -r subdir; do
            [[ -n "$subdir" ]] || continue

            # Skip entries that IDE regenerates or are personal state
            local should_skip=false
            local skip_entry
            for skip_entry in "${JETBRAINS_SKIP_ENTRIES[@]}"; do
                if [[ "$subdir" == "$skip_entry" ]]; then
                    should_skip=true
                    break
                fi
            done
            [[ "$should_skip" == false ]] || continue

            if [[ -d "${git_root}/${jetbrains_dir}/${subdir}" ]] && [[ ! -e "${worktree_path}/${jetbrains_dir}/${subdir}" ]]; then
                ln -s "${git_root}/${jetbrains_dir}/${subdir}" "${worktree_path}/${jetbrains_dir}/${subdir}"
                symlinked_dirs+=("$subdir")
            fi
        done < <(printf '%s\n' "${ignored_files[@]}" | grep "^${jetbrains_dir}/" | sed "s|^${jetbrains_dir}/||; s|/.*||" | sort -u)

        # Copy regular files (not inside symlinked subdirs)
        local file
        for file in "${ignored_files[@]}"; do
            [[ "$file" == "${jetbrains_dir}/"* ]] || continue
            local rel="${file#${jetbrains_dir}/}"
            local top_level="${rel%%/*}"

            # Skip entries that IDE regenerates or are personal state
            local should_skip=false
            local skip_entry
            for skip_entry in "${JETBRAINS_SKIP_ENTRIES[@]}"; do
                if [[ "$top_level" == "$skip_entry" ]]; then
                    should_skip=true
                    break
                fi
            done
            [[ "$should_skip" == false ]] || continue

            # Skip if this file is inside a symlinked subdir
            if [[ -d "${git_root}/${jetbrains_dir}/${top_level}" ]]; then
                continue
            fi

            # Never write through a symlinked directory (e.g. a restored archive's) out of the worktree
            if ! _dest_stays_inside "$worktree_path" "$file"; then
                warn "Skipping ${file}: its directory in the worktree resolves outside of it"
                continue
            fi
            # Copy the file, never over one the worktree already has (restored archive)
            [[ ! -e "${worktree_path}/${file}" && ! -L "${worktree_path}/${file}" ]] || continue
            local target_dir
            target_dir=$(dirname "${worktree_path}/${file}")
            mkdir -p "$target_dir"
            cp -a "${git_root}/${file}" "${worktree_path}/${file}"
        done

        print_green "${jetbrains_dir}/ settings copied" >&2
    done

    # Copy remaining gitignored files (not in JetBrains dirs)
    local file
    local copied_other=false
    for file in "${ignored_files[@]}"; do
        # Skip JetBrains config dirs (already handled)
        local skip=false
        for jetbrains_dir in "${JETBRAINS_CONFIG_DIRS[@]}"; do
            if [[ "$file" == "${jetbrains_dir}/"* ]]; then
                skip=true
                break
            fi
        done
        [[ "$skip" == false ]] || continue

        # Never write through a symlinked directory (e.g. a restored archive's) out of the worktree
        if ! _dest_stays_inside "$worktree_path" "$file"; then
            warn "Skipping ${file}: its directory in the worktree resolves outside of it"
            continue
        fi
        # Never copy over a file the worktree already has (restored archive)
        [[ ! -e "${worktree_path}/${file}" && ! -L "${worktree_path}/${file}" ]] || continue

        local target_dir
        target_dir=$(dirname "${worktree_path}/${file}")
        mkdir -p "$target_dir"
        cp -a "${git_root}/${file}" "${worktree_path}/${file}"

        if [[ "$copied_other" == false ]]; then
            copied_other=true
            print_green "Copying gitignored files:" >&2
        fi
        echo "  ${file}" >&2
    done
}

# Propagate mise trust from the source repo to a new worktree
#
# mise trusts config files by canonicalized absolute path, so a worktree's
# checkout of the same .mise.toml is a different trust key and would prompt
# again on first use. If the source repo's own config is trusted, trust the
# worktree's copy too.
#
# Silent no-op if mise is not installed or the source repo isn't trusted.
# Trust on parent dirs already applies to the worktree path transitively,
# so we only act when the project root itself is explicitly trusted.
#
# Usage: maybe_propagate_mise_trust <git_root> <worktree_path>
maybe_propagate_mise_trust() {
    local git_root="$1"
    local worktree_path="$2"

    command -v mise >/dev/null 2>&1 || return 0

    # `mise trust --show -C <dir>` prints "<path>: trusted|untrusted" for each
    # mise config in <dir> and its parents. Paths starting with $HOME are
    # abbreviated with a leading ~.
    local show_output
    show_output=$(mise trust --show -C "$git_root" 2>/dev/null || true)

    local found_trusted=false
    local line
    while IFS= read -r line; do
        [[ "$line" == "~"* ]] && line="${HOME}${line:1}"
        if [[ "$line" == "${git_root}: trusted" ]]; then
            found_trusted=true
            break
        fi
    done <<< "$show_output"

    [[ "$found_trusted" == true ]] || return 0

    if mise trust -C "$worktree_path" >/dev/null 2>&1; then
        print_green "mise: trusted config in worktree" >&2
    else
        warn "mise: failed to trust config in worktree: $worktree_path"
    fi
}

# Print the candidate Claude Code config files, one per line, deduped, existing only
#
# Claude Code keeps per-directory project state in a `.projects` map inside one or
# more `.claude.json` files: the default config in $HOME, an optional config under
# $CLAUDE_CONFIG_DIR, and one per auth-switch profile under $HOME/.claude-profiles/.
#
# Usage: _claude_config_files
_claude_config_files() {
    local -a candidates=()

    candidates+=("${HOME}/.claude.json")

    if [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then
        candidates+=("${CLAUDE_CONFIG_DIR}/.claude.json")
    fi

    # The glob may not match any profile - guard it so set -e doesn't abort
    local f
    for f in "${HOME}"/.claude-profiles/*/.claude.json; do
        [[ -e "$f" ]] && candidates+=("$f") || true
    done

    # Emit existing files, deduped, preserving first-seen order
    local -a seen=()
    for f in "${candidates[@]}"; do
        [[ -f "$f" ]] || continue
        local already=false
        local s
        for s in "${seen[@]}"; do
            [[ "$s" == "$f" ]] && { already=true; break; }
        done
        [[ "$already" == true ]] && continue
        seen+=("$f")
        printf '%s\n' "$f"
    done
}

# Keys copied from the root repo's project entry onto a new worktree's entry.
# Only trust/onboarding state and MCP/tool config inherit - never session metrics
# (last*), example files, or other per-directory bookkeeping.
readonly CLAUDE_COPY_KEYS_JSON='[
  "hasTrustDialogAccepted",
  "hasCompletedProjectOnboarding",
  "projectOnboardingSeenCount",
  "hasClaudeMdExternalIncludesApproved",
  "hasClaudeMdExternalIncludesWarningShown",
  "allowedTools",
  "enabledMcpjsonServers",
  "disabledMcpjsonServers",
  "mcpServers",
  "mcpContextUris"
]'

# Propagate Claude Code trust/config from the root repo to a new worktree
#
# Claude Code trust is per-directory (keyed by absolute path in the `.projects`
# map), so a fresh worktree is untrusted and re-prompts on first use. For each
# config file, if the root repo's entry is trusted, copy the trust/onboarding
# and MCP/tool keys onto the worktree's entry. The copy is gated per file: a
# config where the root isn't trusted contributes nothing (no blind flip).
#
# Silent no-op if jq is missing or no config trusts the root.
#
# Usage: maybe_propagate_claude_trust <git_root> <worktree_path>
maybe_propagate_claude_trust() {
    local git_root="$1"
    local worktree_path="$2"

    command -v jq >/dev/null 2>&1 || return 0

    local updated=0
    local f
    while IFS= read -r f; do
        # Gate: only inherit when the source entry exists and is trusted in this file
        local trusted
        trusted=$(jq -r --arg root "$git_root" '.projects[$root].hasTrustDialogAccepted // false' "$f" 2>/dev/null || echo false)
        [[ "$trusted" == "true" ]] || continue

        # Temp in the same directory as the target so the final mv is an atomic
        # same-filesystem rename (mktemp's default /tmp would be cross-device)
        local tmp
        tmp=$(mktemp "$(dirname "$f")/.claude.json.XXXXXX") || { warn "claude: mktemp failed for $f"; continue; }

        # Preserve original file mode for the atomic replacement
        cp -p "$f" "$tmp" 2>/dev/null || { warn "claude: cp -p failed for $f"; rm -f "$tmp"; continue; }

        if jq --arg root "$git_root" --arg wt "$worktree_path" --argjson keys "$CLAUDE_COPY_KEYS_JSON" '
                (.projects[$root]) as $src
                | ($src | with_entries(select([.key] | inside($keys)))) as $picked
                | .projects[$wt] = ((.projects[$wt] // {}) + $picked)
            ' "$f" > "$tmp" 2>/dev/null && jq empty "$tmp" >/dev/null 2>&1; then
            if mv "$tmp" "$f"; then
                updated=$((updated + 1))
            else
                warn "claude: failed to replace $f"
                rm -f "$tmp"
            fi
        else
            warn "claude: failed to update $f"
            rm -f "$tmp"
        fi
    done < <(_claude_config_files)

    if [[ "$updated" -gt 0 ]]; then
        print_green "claude: trust+config inherited from root in ${updated} config(s) for worktree" >&2
    fi
}

# Remove a directory's project entry from every Claude Code config file
#
# Symmetric cleanup for maybe_propagate_claude_trust: when a worktree is removed,
# drop its `.projects[<dir>]` entry so stale per-directory state doesn't linger.
#
# Silent no-op if jq is missing or no config has an entry for the directory.
#
# Usage: remove_claude_project_entry <dir_path>
remove_claude_project_entry() {
    local dir_path="$1"

    command -v jq >/dev/null 2>&1 || return 0

    local removed=0
    local f
    while IFS= read -r f; do
        local exists
        exists=$(jq -r --arg dir "$dir_path" 'if (.projects | has($dir)) then "true" else "false" end' "$f" 2>/dev/null || echo false)
        [[ "$exists" == "true" ]] || continue

        # Temp in the same directory as the target so the final mv is an atomic
        # same-filesystem rename (mktemp's default /tmp would be cross-device)
        local tmp
        tmp=$(mktemp "$(dirname "$f")/.claude.json.XXXXXX") || { warn "claude: mktemp failed for $f"; continue; }

        cp -p "$f" "$tmp" 2>/dev/null || { warn "claude: cp -p failed for $f"; rm -f "$tmp"; continue; }

        if jq --arg dir "$dir_path" 'del(.projects[$dir])' "$f" > "$tmp" 2>/dev/null && jq empty "$tmp" >/dev/null 2>&1; then
            if mv "$tmp" "$f"; then
                removed=$((removed + 1))
            else
                warn "claude: failed to replace $f"
                rm -f "$tmp"
            fi
        else
            warn "claude: failed to update $f"
            rm -f "$tmp"
        fi
    done < <(_claude_config_files)

    if [[ "$removed" -gt 0 ]]; then
        print_green "claude: removed project entry from ${removed} config(s)" >&2
    fi
}

#
# Worktree signals: unversioned files worth keeping, Claude sessions
#

# Marker written at the root of a removed worktree whose unversioned files were kept in place
readonly WORKTREE_ARCHIVED_MARKER=".worktree-archived"

# Directories that only a tool creates, for its own output or cache, whatever lies next to them
readonly TOOL_OUTPUT_DIRS=(.gradle .kotlin node_modules .next .nx .venv __pycache__ .pytest_cache .ruff_cache .mypy_cache)

# Directory names people also use for their own files. Such a directory is build output only
# next to a tracked build file of a tool that writes a directory of that name. Kept short on
# purpose: a missing entry leaves build output on the disk, a wrong one deletes data.
declare -grA BUILD_DIR_FILES=(
    [build]="build.gradle build.gradle.kts settings.gradle settings.gradle.kts package.json pyproject.toml setup.py"
    [coverage]="package.json"
    [dist]="package.json pyproject.toml setup.py"
    [out]="next.config.js next.config.mjs next.config.ts"
    [target]="pom.xml Cargo.toml build.sbt"
)

# Directories with IDE settings (worktree_idea_is_expendable decides about the one at the root of a
# worktree that is being removed). They hold work too (shelved changes, HTTP requests, run
# configurations, breakpoints in workspace.xml, data sources), so only the files listed here
# go: what the IDE writes again from the build files when it opens the project. * stands for
# anything but "/", ** for that too. Everything else in them is data.
readonly IDE_SETTINGS_DIRS=(.idea .settings)
readonly IDE_REGENERATED_FILES=(
    .idea/modules.xml .idea/compiler.xml .idea/gradle.xml .idea/misc.xml .idea/jarRepositories.xml
    '.idea/*.iml' '.idea/modules/**.iml' '.idea/libraries/Gradle__*.xml' '.idea/libraries/Maven__*.xml'
    .settings/org.eclipse.buildship.core.prefs .settings/org.eclipse.m2e.core.prefs
)
readonly REGENERABLE_FILE_NAMES=(.project .classpath .factorypath .flattened-pom.xml)
readonly REGENERABLE_FILE_SUFFIXES=(.class .iml .tsbuildinfo)

# What load_build_output_rules read about one checkout. The keys are relative paths with a
# leading "/", so that no path is an empty or special subscript.
_BUILD_OUTPUT_CHECKOUT="" # empty: nothing loaded, everything counts as data
declare -gA _BUILD_OUTPUT_TRACKED_DIRS=() _BUILD_OUTPUT_IGNORED_DIRS=() _BUILD_OUTPUT_TRACKED_FILES=() _BUILD_OUTPUT_DIR_KINDS=()

# git without the environment settings that change how it reads paths given to it
_git_plain_paths() {
    env -u GIT_LITERAL_PATHSPECS -u GIT_GLOB_PATHSPECS -u GIT_NOGLOB_PATHSPECS -u GIT_ICASE_PATHSPECS git "$@"
}

# Fill an array from a file of NUL-terminated records that ends with an empty one, which the
# writer adds after everything else succeeded. Without it the list was cut short (a full disk, a
# killed command, a read error), and this fails. The empty record is not part of the array.
# Usage: read_complete_list <file> <array name>
read_complete_list() {
    local -n _complete_list="$2"
    _complete_list=()
    mapfile -d '' -t _complete_list < "$1" || return 1
    [[ ${#_complete_list[@]} -gt 0 && -z "${_complete_list[-1]}" ]] || { _complete_list=(); return 1; }
    unset '_complete_list[-1]'
}

# Read what is_build_output needs to know about a checkout: its directories with tracked files,
# those of them that are ignored folders, and its tracked build files. Call it again before
# every decision to delete. Returns non-zero when any of it cannot be read completely;
# is_build_output then says no to everything.
#
# A folder is ignored when the ignore rules match it, or would match any file or directory put
# into it: data/* with an exception for data/README.md means the same as data/.
# Usage: load_build_output_rules <checkout>
load_build_output_rules() {
    local checkout list_file input_file errors_file file dir="" name names i status=0
    local -a files=() dirs=() answers=()
    local -A build_file_names=()
    _BUILD_OUTPUT_CHECKOUT=""
    _BUILD_OUTPUT_TRACKED_DIRS=()
    _BUILD_OUTPUT_IGNORED_DIRS=()
    _BUILD_OUTPUT_TRACKED_FILES=()
    _BUILD_OUTPUT_DIR_KINDS=()
    checkout=$(realpath -e -- "$1") || return 1
    make_temp_file list_file || return 1
    make_temp_file input_file || return 1
    make_temp_file errors_file || return 1

    git -C "$checkout" ls-files -z > "$list_file" && printf '\0' >> "$list_file" || return 1
    read_complete_list "$list_file" files || return 1
    for names in "${BUILD_DIR_FILES[@]}"; do
        for name in $names; do
            build_file_names["/$name"]=1
        done
    done
    for file in "${files[@]}"; do
        if [[ -n "${build_file_names["/${file##*/}"]:-}" ]]; then
            _BUILD_OUTPUT_TRACKED_FILES["/$file"]=1
        fi
        [[ "$file" == */* && "${file%/*}" != "$dir" ]] || continue
        dir="${file%/*}"
        # Every directory above a tracked file holds one too
        file="$dir"
        while [[ -z "${_BUILD_OUTPUT_TRACKED_DIRS["/$file"]:-}" ]]; do
            _BUILD_OUTPUT_TRACKED_DIRS["/$file"]=1
            [[ "$file" == */* ]] || break
            file="${file%/*}"
        done
    done

    # --no-index: a force-added file does not make an ignored directory less ignored. The "./"
    # keeps a name such as ":" from being read as pathspec magic. With -v -n git answers for
    # every path, four fields each, so a missing answer shows. A warning, such as an unreadable
    # .gitignore, means the answers may be wrong.
    dirs=("${!_BUILD_OUTPUT_TRACKED_DIRS[@]}")
    if [[ ${#dirs[@]} -gt 0 ]]; then
        for dir in "${dirs[@]}"; do
            printf './%s\0./%s/any-file\0./%s/any-dir/\0' "${dir#/}" "${dir#/}" "${dir#/}" || return 1
        done > "$input_file" || return 1
        _git_plain_paths -C "$checkout" check-ignore --no-index -v -n -z --stdin < "$input_file" > "$list_file" 2> "$errors_file" || status=$?
        [[ "$status" -le 1 && ! -s "$errors_file" ]] || return 1
        mapfile -d '' -t answers < "$list_file" || return 1
        [[ ${#answers[@]} -eq $(( ${#dirs[@]} * 12 )) ]] || return 1
        for (( i = 0; i < ${#answers[@]}; i += 4 )); do
            # source, line, pattern, path: no source when nothing matches, "!" for an exception
            [[ -n "${answers[i]}" && "${answers[i + 2]}" != '!'* ]] || continue
            _BUILD_OUTPUT_IGNORED_DIRS["${dirs[i / 12]}"]=1
        done
    fi
    _BUILD_OUTPUT_CHECKOUT="$checkout"
}

# Decide whether an unversioned file or directory is build output or IDE files that a tool makes
# again, so that deleting it loses nothing. This is the only place that decides it, for
# git wt-cleanup, git wt-clean-builds and scripts that source this library. Everything it does
# not know for certain is data:
#   - a directory of TOOL_OUTPUT_DIRS, or one of BUILD_DIR_FILES that git ignores and that has a
#     tracked build file of its tool beside it, is build output with everything in it, unless it
#     holds a tracked file, is a repository itself, is a symlink or cannot be read
#   - in a directory of IDE_SETTINGS_DIRS only the files of IDE_REGENERATED_FILES go
#   - every other directory that git ignores or that holds no tracked file is data with
#     everything in it, whatever the names below it: data/renders/out, vendor/package/build
#   - in the directories left, those with source code, only the files of REGENERABLE_FILE_* go
# Sets BUILD_OUTPUT_REFUSAL to why a directory is data, and BUILD_OUTPUT_DATA_DIR to the
# directory above it that makes it data, if there is one.
# Call load_build_output_rules first, and both in the same shell: the answers are cached.
# Usage: is_build_output <path relative to the checkout>
BUILD_OUTPUT_REFUSAL=""
BUILD_OUTPUT_DATA_DIR=""
# shellcheck disable=SC2034 # both are read by the scripts that source this
is_build_output() {
    local path="${1%/}" rest prefix="" name kind entry
    BUILD_OUTPUT_REFUSAL="git cannot tell what is tracked and ignored here"
    BUILD_OUTPUT_DATA_DIR=""
    [[ -n "$_BUILD_OUTPUT_CHECKOUT" ]] || return 1
    BUILD_OUTPUT_REFUSAL="not a path inside the checkout"
    [[ -n "$path" && "/${path}/" != *//* && "/${path}/" != */./* && "/${path}/" != */../* ]] || return 1

    # From the top down: the first directory that is output or data decides for all below it
    rest="$path"
    while [[ -n "$rest" ]]; do
        name="${rest%%/*}"
        prefix="${prefix:+${prefix}/}${name}"
        if [[ "$rest" == */* ]]; then rest="${rest#*/}"; else rest=""; fi

        if [[ -z "$rest" && ( -L "${_BUILD_OUTPUT_CHECKOUT}/${prefix}" || ! -d "${_BUILD_OUTPUT_CHECKOUT}/${prefix}" ) ]]; then
            BUILD_OUTPUT_REFUSAL="not a directory"
            [[ -f "${_BUILD_OUTPUT_CHECKOUT}/${prefix}" && ! -L "${_BUILD_OUTPUT_CHECKOUT}/${prefix}" ]] || return 1
            for entry in "${REGENERABLE_FILE_NAMES[@]}"; do
                [[ "$name" != "$entry" ]] || return 0
            done
            for entry in "${REGENERABLE_FILE_SUFFIXES[@]}"; do
                [[ "$name" != *"$entry" ]] || return 0
            done
            return 1
        fi

        kind="${_BUILD_OUTPUT_DIR_KINDS["/$prefix"]:-}"
        if [[ -z "$kind" ]]; then
            _build_output_dir_kind "$prefix"
            kind="$REPLY"
            _BUILD_OUTPUT_DIR_KINDS["/$prefix"]="$kind"
        fi
        case "$kind" in
            output) return 0 ;;
            source) ;;
            ide)
                BUILD_OUTPUT_REFUSAL="IDE settings"
                [[ -n "$rest" && -f "${_BUILD_OUTPUT_CHECKOUT}/${path}" && ! -L "${_BUILD_OUTPUT_CHECKOUT}/${path}" ]] || return 1
                rest="${name}/${rest}"
                for entry in "${IDE_REGENERATED_FILES[@]}"; do
                    # shellcheck disable=SC2053 # a glob on purpose; its * would match "/" as well
                    if [[ "$rest" == $entry && ( "$entry" == *'**'* || "${rest//[!\/]/}" == "${entry//[!\/]/}" ) ]]; then
                        return 0
                    fi
                done
                return 1
                ;;
            data:*)
                BUILD_OUTPUT_REFUSAL="${kind#data:}"
                if [[ -n "$rest" ]]; then
                    BUILD_OUTPUT_DATA_DIR="$prefix"
                    BUILD_OUTPUT_REFUSAL="inside ${prefix}/, which git ignores or does not track"
                fi
                return 1
                ;;
        esac
    done
    BUILD_OUTPUT_REFUSAL="holds tracked files"
    return 1
}

# Set REPLY to "output", "source" (holds tracked files, look further down), "ide" (IDE settings,
# each file is judged by its name) or "data:<why>" for
# one directory, taking for granted that every directory above it is "source"
_build_output_dir_kind() {
    local rel="$1" name="${1##*/}" parent="" entry class="" beside=false status=0
    local dir="${_BUILD_OUTPUT_CHECKOUT}/${rel}"
    [[ "$rel" != */* ]] || parent="${rel%/*}/"

    if [[ -L "$dir" || ! -d "$dir" ]]; then
        REPLY="data:a symlink or no directory"
        return 0
    fi

    for entry in "${IDE_SETTINGS_DIRS[@]}"; do
        [[ "$name" != "$entry" ]] || class=ide
    done
    for entry in "${TOOL_OUTPUT_DIRS[@]}"; do
        [[ "$name" != "$entry" ]] || class=tool
    done
    # A fixed list of names, because any other name must not be used as a subscript unchecked
    for entry in "${!BUILD_DIR_FILES[@]}"; do
        [[ "$name" != "$entry" ]] || class=generic
    done

    REPLY="data:git ignores it or does not track it"
    if [[ -n "$class" ]]; then
        if [[ ! -r "$dir" || ! -x "$dir" ]]; then
            REPLY="data:cannot be read"
            return 0
        elif [[ -e "${dir}/.git" || -L "${dir}/.git" ]]; then
            REPLY="data:a git repository"
            return 0
        elif [[ "$class" == ide ]]; then
            REPLY=ide
            return 0
        elif [[ -n "${_BUILD_OUTPUT_TRACKED_DIRS["/$rel"]:-}" ]]; then
            : # decided below, like any directory with tracked files
        elif [[ "$class" == tool ]]; then
            REPLY=output
            return 0
        else
            for entry in ${BUILD_DIR_FILES[$name]}; do
                if [[ -n "${_BUILD_OUTPUT_TRACKED_FILES["/${parent}${entry}"]:-}" \
                    && -f "${_BUILD_OUTPUT_CHECKOUT}/${parent}${entry}" && ! -L "${_BUILD_OUTPUT_CHECKOUT}/${parent}${entry}" ]]; then
                    beside=true
                fi
            done
            if [[ "$beside" == false ]]; then
                REPLY="data:no tracked build file beside it that makes a ${name}/ directory"
            else
                # Not ignored means the project does not treat it as output: somebody may be
                # about to commit it
                _git_plain_paths -C "$_BUILD_OUTPUT_CHECKOUT" check-ignore -q -- "./$rel" 2>/dev/null || status=$?
                case "$status" in
                    0) REPLY=output; return 0 ;;
                    1) REPLY="data:git does not ignore it" ;;
                    *) REPLY="data:git check-ignore failed" ;;
                esac
            fi
        fi
    fi

    if [[ -n "${_BUILD_OUTPUT_TRACKED_DIRS["/$rel"]:-}" && -z "${_BUILD_OUTPUT_IGNORED_DIRS["/$rel"]:-}" ]]; then
        REPLY=source
    fi
}

# True when the .idea/ at the root of a worktree goes with the worktree, whatever git ignores or
# does not track in it. git wt copies .idea/ from the main checkout (warmup_worktree), so the
# settings live there, and what was made only in the worktree, shelved changes and run
# configurations included, is accepted as lost. This is a decision about removing a worktree, not
# build output: is_build_output does not know it, so git wt-clean-builds, submodules and nested
# .idea/ directories are not affected, and a worktree that stays keeps all of it.
# Not when .idea is a symlink, when a git repository lies in it (or anything named objects, which
# a bare one has), when something is mounted in it, or when it cannot be searched completely.
# Usage: worktree_idea_is_expendable <worktree_path>
worktree_idea_is_expendable() {
    local dir="$1/.idea" found mounts
    [[ -d "$dir" && ! -L "$dir" ]] || return 1
    found=$(find -P "$dir" \( -name .git -o -name objects \) -print -quit) && [[ -z "$found" ]] || return 1
    mounts=$(mounts_at_or_below "$dir") && [[ -z "$mounts" ]]
}

# Follow a path one component and one symlink at a time. Returns 1 when it enters a directory at
# any hop, 2 when that cannot be told, and 0 otherwise, with the path it ends at in REPLY.
# Usage: _follow_path <absolute path> <resolved directory>
_follow_path() {
    local rest="${1#/}" current="" part link hops=0
    while [[ -n "$rest" ]]; do
        part="${rest%%/*}"
        if [[ "$rest" == */* ]]; then rest="${rest#*/}"; else rest=""; fi
        case "$part" in
            "" | .) continue ;;
            ..) current="${current%/*}"; continue ;;
        esac
        # Without search permission a symlink looks like a missing file
        [[ ! -d "${current:-/}" || -x "${current:-/}" ]] || return 2
        current="${current}/${part}"
        [[ "${current}/" != "${2}/"* ]] || return 1
        if [[ -L "$current" ]]; then
            hops=$((hops + 1))
            [[ "$hops" -le 40 ]] && link=$(readlink -n -- "$current" && echo x) || return 2
            link="${link%x}"
            if [[ "$link" == /* ]]; then current=""; else current="${current%/*}"; fi
            rest="${link}${rest:+/${rest}}"
        fi
    done
    REPLY="${current:-/}"
}

# True when no other checkout of the repository needs a worktree for its .idea/: the .idea of the
# main checkout and of every other registered worktree neither is nor holds a symlink that enters
# the worktree at any hop, also in the directories such symlinks lead to. Removing the worktree
# would take the settings of that checkout away. Otherwise, and whenever that cannot be told,
# IDEA_LINK_REFUSAL says why; it then starts with "cannot tell" or "the .idea/ of".
# Usage: other_ideas_stay_out <worktree_path> <main_repo_root>
IDEA_LINK_REFUSAL=""
# shellcheck disable=SC2034 # read by the scripts that source this
other_ideas_stay_out() {
    local main_root="$2" unknown="cannot tell whether the .idea/ of another checkout leads into it"
    local worktree work_tree checkout list_file link start seen status
    local -a checkouts=() queue=() visited=() links=()
    IDEA_LINK_REFUSAL="${unknown}: git cannot list the checkouts"
    make_temp_file list_file || return 1
    _resolve_path "$1" || return 1
    worktree="$REPLY"
    _read_linked_worktrees "$main_root" || return 1

    # The main checkout is where git lists it, or where core.worktree says. Of one whose git dir
    # lies elsewhere git lists only that git dir, which looks like a bare repository.
    checkouts=("$main_root" "${_LINKED_WORKTREES[@]}")
    if work_tree=$(git -C "$main_root" config --get core.worktree); then
        [[ "$work_tree" == /* ]] || work_tree="$(git -C "$main_root" rev-parse --absolute-git-dir)/${work_tree}"
        checkouts+=("$work_tree")
    elif [[ ! -e "${main_root}/.git" && "$(git -C "$main_root" config --type=bool --get core.bare)" != true ]]; then
        IDEA_LINK_REFUSAL="${unknown}: git does not know where the main checkout of ${main_root} is"
        return 1
    fi

    for checkout in "${checkouts[@]}"; do
        [[ "$checkout" != "$worktree" ]] || continue
        if [[ ! -d "$checkout" || ! -x "$checkout" ]]; then
            IDEA_LINK_REFUSAL="${unknown}: the registered checkout ${checkout} is missing or cannot be read; repair it, or run git worktree prune if it is gone for good (git worktree unlock first if it is locked)"
            return 1
        fi
        queue=()
        [[ ! -e "${checkout}/.idea" && ! -L "${checkout}/.idea" ]] || queue=("${checkout}/.idea")
        while [[ ${#queue[@]} -gt 0 ]]; do
            link="${queue[0]}"
            queue=("${queue[@]:1}")
            status=0
            _follow_path "$link" "$worktree" || status=$?
            start="$REPLY"
            if [[ "$status" -eq 1 ]]; then
                IDEA_LINK_REFUSAL="the .idea/ of ${checkout} leads into it through ${link}"
                return 1
            fi
            IDEA_LINK_REFUSAL="${unknown}: cannot follow ${link} of ${checkout}"
            # A directory around the worktree leads into it as well, but it is too much to search
            [[ "$status" -eq 0 && "${worktree}/" != "${start%/}/"* ]] || return 1
            [[ -d "$start" ]] || continue
            for seen in "${visited[@]}"; do
                [[ "${start}/" != "${seen}/"* ]] || continue 2
            done
            visited+=("$start")
            timeout 20 find -P "$start" -type l -print0 > "$list_file" 2>/dev/null && printf '\0' >> "$list_file" \
                && read_complete_list "$list_file" links && [[ ${#links[@]} -le 5000 ]] || return 1
            queue+=("${links[@]}")
        done
    done
    IDEA_LINK_REFUSAL=""
}

# List a worktree's "keeper" files: untracked and ignored files that are neither build output
# nor files an IDE writes again (see is_build_output), not in an .idea/ that goes with the
# worktree (see worktree_idea_is_expendable), and not an identical copy of the same path in the main
# repo (warmup_worktree copies those in, so they carry no worktree-specific value) that stays
# there, i.e. that is not build output there.
# Ignored directories are listed collapsed by git, so build output is never walked;
# collapsed directories that are not build output (e.g. .claude/plans/) are expanded.
# Git may list a collapsed directory and its subdirectory both, hence the dedupe.
#
# Everything left out (build output, files the IDE writes again, .idea/, identical copies) is written
# to <discarded_file> in the same way when given, so a caller can show what a forced
# removal would delete.
#
# Fifos, sockets and empty directories are neither kept nor listed as discarded.
#
# Returns non-zero when any part of the worktree could not be listed (git failure or
# warning, unreadable directory, file vanishing mid-walk). The output is then incomplete
# and must never be used to decide what survives a removal.
#
# Output: NUL-terminated paths relative to the worktree root, then an empty record. Read it, and
# the discarded file, with read_complete_list, which fails when that record is missing.
# Usage: list_worktree_keeper_files <worktree_path> [main_repo_root] [discarded_file]
list_worktree_keeper_files() {
    local worktree_path="$1"
    local main_root="${2:-}"
    local discarded_file="${3:-/dev/null}"

    local raw_file errors_file expanded_file
    make_temp_file raw_file || return 1
    make_temp_file errors_file || return 1
    make_temp_file expanded_file || return 1

    # git ls-files only warns, and still exits 0, about a directory it cannot read
    local -a raw=() expanded=() candidates=()
    if ! git -C "$worktree_path" ls-files -z --others --exclude-standard > "$raw_file" 2> "$errors_file" \
        || ! git -C "$worktree_path" ls-files -z --others --ignored --exclude-standard --directory >> "$raw_file" 2>> "$errors_file" \
        || ! printf '\0' >> "$raw_file" \
        || [[ -s "$errors_file" ]] \
        || ! read_complete_list "$raw_file" raw \
        || ! load_build_output_rules "$worktree_path"; then
        cat -- "$errors_file" >&2
        warn "Cannot list the unversioned files of $worktree_path"
        return 1
    fi

    # Every write is checked: a full disk must not turn into a short list
    local entry path idea_goes=false
    ! worktree_idea_is_expendable "$worktree_path" || idea_goes=true
    : > "$discarded_file" || return 1
    for entry in "${raw[@]}"; do
        if [[ "$entry" == "$WORKTREE_ARCHIVED_MARKER" ]] || [[ "$idea_goes" == true && "$entry" == .idea/* ]] || is_build_output "$entry"; then
            printf '%s\0' "$entry" >> "$discarded_file" || return 1
        elif [[ "$entry" == */ ]]; then
            # The files in it one by one: a directory with IDE settings holds both kinds. The
            # "./" prefix keeps an entry starting with "-" from being parsed as a find option.
            if ! (cd -- "$worktree_path" && find "./${entry%/}" \( -type f -o -type l \) -printf '%p\0') > "$expanded_file" \
                || ! printf '\0' >> "$expanded_file" \
                || ! read_complete_list "$expanded_file" expanded; then
                warn "Cannot list everything under ${worktree_path}/${entry}"
                return 1
            fi
            for path in "${expanded[@]}"; do
                path="${path#./}"
                if is_build_output "$path"; then
                    printf '%s\0' "$path" >> "$discarded_file" || return 1
                else
                    candidates+=("$path")
                fi
            done
        else
            candidates+=("$entry")
        fi
    done

    # When what the comparison needs to know cannot be read, nothing counts as copied there
    if [[ -n "$main_root" && ${#candidates[@]} -gt 0 ]] && ! _prepare_main_repo_comparison "$worktree_path" "$main_root"; then
        main_root=""
    fi
    local -A listed=()
    for entry in "${candidates[@]}"; do
        [[ -z "${listed["/$entry"]:-}" ]] || continue
        listed["/$entry"]=1
        if [[ -n "$main_root" ]] && _is_same_as_main_repo "$entry"; then
            printf '%s\0' "$entry" >> "$discarded_file" || return 1
            continue
        fi
        printf '%s\0' "$entry" || return 1
    done
    printf '\0' >> "$discarded_file" || return 1
    printf '\0' || return 1
    rm -f -- "$raw_file" "$errors_file" "$expanded_file"
}

# Set _LINKED_WORKTREES to the resolved paths of a repository's linked worktrees
# Usage: _read_linked_worktrees <main_repo_root>
_LINKED_WORKTREES=()
_read_linked_worktrees() {
    local list_file line first=true
    local -a lines=()
    _LINKED_WORKTREES=()
    make_temp_file list_file || return 1
    git -C "$1" worktree list --porcelain -z > "$list_file" && printf '\0' >> "$list_file" || return 1
    read_complete_list "$list_file" lines || return 1
    for line in "${lines[@]}"; do
        [[ "$line" == "worktree "* ]] || continue
        # The first one is the main checkout
        if [[ "$first" == true ]]; then
            first=false
            continue
        fi
        _resolve_path "${line#worktree }" || return 1
        _LINKED_WORKTREES+=("$REPLY")
    done
    [[ "$first" == false ]]
}

# Set REPLY to the resolved path, also when it ends with a newline, which $(...) would drop
_resolve_path() {
    REPLY=""
    IFS= read -r -d '' REPLY < <(realpath -z -m -- "$1") && [[ "$REPLY" == /* ]]
}

# Read once per listing what _is_same_as_main_repo needs: both checkouts resolved, the linked
# worktrees, and the main checkout's build output rules, which replace those loaded before
# Usage: _prepare_main_repo_comparison <worktree_path> <main_repo_root>
_COMPARED_WORKTREE=""
_COMPARED_MAIN=""
declare -gA _COMPARED_MAIN_DIRS=()
_prepare_main_repo_comparison() {
    _COMPARED_MAIN_DIRS=()
    _resolve_path "$1" || return 1
    _COMPARED_WORKTREE="$REPLY"
    _resolve_path "$2" || return 1
    _COMPARED_MAIN="$REPLY"
    _read_linked_worktrees "$2" && load_build_output_rules "$2"
}

# Set REPLY to the real path of a directory of the main checkout when copies in it stay there, or
# to nothing. They do not when that path, which symlinks can lead elsewhere, lies outside the
# main checkout, in a linked worktree, or in a repository of its own inside the main checkout,
# which git wt-clean-builds may clean by that repository's rules. Remembered per directory.
# Usage: _main_dir_of_copies <dir relative to the main checkout, "" for its root>
_main_dir_of_copies() {
    local key="/$1" dir linked
    REPLY="${_COMPARED_MAIN_DIRS["$key"]:-}"
    if [[ -z "$REPLY" ]]; then
        _resolve_path "${_COMPARED_MAIN}/$1" || REPLY="-"
        [[ "${REPLY}/" == "${_COMPARED_MAIN}/"* ]] || REPLY="-"
        for linked in "${_LINKED_WORKTREES[@]}"; do
            [[ "${REPLY}/" != "${linked}/"* ]] || REPLY="-"
        done
        dir="$REPLY"
        while [[ "$dir" == "${_COMPARED_MAIN}/"* ]]; do
            if [[ -e "${dir}/.git" || -L "${dir}/.git" ]]; then
                REPLY="-"
                break
            fi
            dir="${dir%/*}"
        done
        _COMPARED_MAIN_DIRS["$key"]="$REPLY"
    fi
    [[ "$REPLY" != "-" ]] || REPLY=""
}

# True when deleting <rel> with the worktree loses nothing: it is only a symlink to the same path
# in the main repo (warmup_worktree links the directories of .idea/) or the same symlink as
# there, or the main repo has a copy with identical content that stays: see
# _main_dir_of_copies, and it must not be build output of the main checkout, which
# git wt-clean-builds may delete. (The checkouts can differ in that: the build file beside it may
# be on one branch only.) GNU cmp -s returns at once for files of different sizes.
# Call _prepare_main_repo_comparison first, in the same shell.
# Usage: _is_same_as_main_repo <rel>
_is_same_as_main_repo() {
    local rel="$1" dir="" main_real
    local wt_file="${_COMPARED_WORKTREE}/$1" main_file="${_COMPARED_MAIN}/$1"
    [[ -e "$main_file" || -L "$main_file" ]] || return 1
    if [[ -L "$wt_file" ]]; then
        _resolve_path "$main_file" || return 1
        main_real="$REPLY"
        [[ "$main_real" != "${_COMPARED_WORKTREE}/"* ]] || return 1
        if [[ -e "$wt_file" ]] && _resolve_path "$wt_file" && [[ "$REPLY" == "$main_real" ]]; then
            return 0
        fi
        [[ -L "$main_file" ]] && [[ "$(readlink -- "$wt_file")" == "$(readlink -- "$main_file")" ]]
        return
    fi
    [[ -f "$main_file" && ! -L "$main_file" ]] || return 1
    [[ "$rel" != */* ]] || dir="${rel%/*}"
    _main_dir_of_copies "$dir"
    [[ -n "$REPLY" ]] || return 1
    main_real="${REPLY}/${rel##*/}"
    cmp -s -- "$wt_file" "$main_file" || return 1
    ! is_build_output "${main_real#"${_COMPARED_MAIN}/"}"
}

# Print "<count> <newest_mtime_epoch> <discarded_count>" of a worktree's keeper
# files ("0 0 N" when there is nothing to keep, "? 0 0" when the worktree could not
# be fully listed). discarded_count counts the unversioned entries removing the
# worktree would delete: build output, files the IDE writes again, .idea/, copies identical to the main repo.
# Usage: worktree_keeper_summary <worktree_path> [main_repo_root]
worktree_keeper_summary() {
    local worktree_path="$1"
    local main_root="${2:-}"
    local list_file discarded_file summary
    local -a keepers=() discarded=()
    make_temp_file list_file || { echo "? 0 0"; return 0; }
    make_temp_file discarded_file || { rm -f -- "$list_file"; echo "? 0 0"; return 0; }
    if ! list_worktree_keeper_files "$worktree_path" "$main_root" "$discarded_file" > "$list_file" 2>/dev/null \
        || ! read_complete_list "$list_file" keepers || ! read_complete_list "$discarded_file" discarded; then
        rm -f -- "$list_file" "$discarded_file"
        echo "? 0 0"
        return 0
    fi
    summary=$( (cd -- "$worktree_path" && [[ ${#keepers[@]} -gt 0 ]] && printf '%s\0' "${keepers[@]}" | xargs -0 -r stat -c '%Y' -- 2>/dev/null || true) \
        | awk 'BEGIN { n = 0; max = 0 } { n++; if ($1 > max) max = $1 } END { print n, max }')
    rm -f -- "$list_file" "$discarded_file"
    echo "$summary ${#discarded[@]}"
}

# Claude Code project directory name for a path: every non-alphanumeric char
# becomes '-'. Claude Code itself cuts names over 200 chars to 200 and appends
# '-<hash>'; this function does not, callers match such names by their prefix.
# Usage: claude_project_slug <dir_path>
claude_project_slug() {
    local path="$1"
    echo "${path//[^a-zA-Z0-9]/-}"
}

# Print the distinct Claude Code projects directories (default, $CLAUDE_CONFIG_DIR,
# auth-switch profiles), resolved through symlinks, one per line
_claude_projects_dirs() {
    local -a candidates=("${HOME}/.claude/projects")
    [[ -n "${CLAUDE_CONFIG_DIR:-}" ]] && candidates+=("${CLAUDE_CONFIG_DIR}/projects")
    local d
    for d in "${HOME}"/.claude-profiles/*/projects; do
        [[ -d "$d" ]] && candidates+=("$d") || true
    done
    for d in "${candidates[@]}"; do
        [[ -d "$d" ]] && readlink -f "$d" || true
    done | sort -u
}

# Print a session index "<slug>\t<session_count>\t<newest_mtime_epoch>" for every
# Claude Code project directory, aggregated across all configs. Sessions are the
# top-level *.jsonl transcripts of the project directory.
# Usage: build_claude_session_index > index_file
build_claude_session_index() {
    local -a dirs=()
    local d
    while IFS= read -r d; do
        dirs+=("$d")
    done < <(_claude_projects_dirs)
    [[ ${#dirs[@]} -gt 0 ]] || return 0

    find "${dirs[@]}" -mindepth 2 -maxdepth 2 -name '*.jsonl' -printf '%T@\t%h\n' 2>/dev/null \
        | awk -F'\t' '{
            n = split($2, parts, "/"); slug = parts[n]; t = int($1)
            count[slug]++; if (t > newest[slug]) newest[slug] = t
        } END { for (s in count) printf "%s\t%d\t%d\n", s, count[s], newest[s] }'
}

# Look up "<session_count> <newest_mtime_epoch>" for a path in a session index file
# Usage: claude_sessions_for_path <index_file> <dir_path>
claude_sessions_for_path() {
    local index_file="$1"
    local slug
    slug=$(claude_project_slug "$2")
    if [[ ${#slug} -le 200 ]]; then
        awk -F'\t' -v slug="$slug" '$1 == slug { n += $2; if ($3 > t) t = $3 } END { print n + 0, t + 0 }' "$index_file"
    else
        awk -F'\t' -v prefix="${slug:0:200}-" 'index($1, prefix) == 1 { n += $2; if ($3 > t) t = $3 } END { print n + 0, t + 0 }' "$index_file"
    fi
}

# Print the newest Claude session activity in a directory or any of its
# subdirectories as epoch seconds (0 when there was none). Looks at every Claude
# projects dir (default, $CLAUDE_CONFIG_DIR, auth-switch profiles) for project dirs
# named like the path's slug or the slug of a path below it ("<slug>-*", which may
# also catch a sibling whose name starts the same: stricter, never laxer), and
# names over 200 chars by their prefix. Every *.jsonl below them counts, sub-agent
# transcripts included: the last "timestamp" in its tail, because file mtimes run
# later than the real activity, or its mtime when it has none. Returns non-zero
# when anything cannot be read or searched (a Claude config dir, a projects dir, a
# project dir, a transcript); callers must treat that as recent activity.
# With a session id, that session's transcripts are left out: <id>.jsonl and
# everything under <id>/ (its sub-agents). An id that is not a plain
# [A-Za-z0-9_-] name leaves nothing out.
# Usage: claude_last_activity_for_path <dir_path> [exclude_session_id]
claude_last_activity_for_path() {
    local slug root projects_dir project transcript ts epoch newest=0
    local exclude_session="${2:-}"
    [[ "$exclude_session" =~ ^[A-Za-z0-9_-]+$ ]] || exclude_session=""

    # An existing but unreadable Claude config dir would hide its sessions
    local -a roots=("${HOME}/.claude" "${HOME}/.claude/projects")
    [[ -z "${CLAUDE_CONFIG_DIR:-}" ]] || roots+=("$CLAUDE_CONFIG_DIR" "${CLAUDE_CONFIG_DIR}/projects")
    if [[ -e "${HOME}/.claude-profiles" || -L "${HOME}/.claude-profiles" ]]; then
        roots+=("${HOME}/.claude-profiles")
        [[ -r "${HOME}/.claude-profiles" && -x "${HOME}/.claude-profiles" ]] || return 1
        for root in "${HOME}"/.claude-profiles/*/ "${HOME}"/.claude-profiles/*/projects; do
            roots+=("$root")
        done
    fi
    for root in "${roots[@]}"; do
        [[ -e "$root" || -L "$root" ]] || continue
        [[ -d "$root" && -r "$root" && -x "$root" ]] || return 1
    done

    slug=$(claude_project_slug "$1")
    local projects_dirs
    projects_dirs=$(_claude_projects_dirs) || return 1
    local -a project_dirs=()
    while IFS= read -r projects_dir; do
        [[ -n "$projects_dir" ]] || continue
        [[ -r "$projects_dir" && -x "$projects_dir" ]] || return 1
        if [[ ${#slug} -le 200 ]]; then
            for project in "${projects_dir}/${slug}" "${projects_dir}/${slug}-"*; do
                if [[ -e "$project" || -L "$project" ]]; then
                    project_dirs+=("$project")
                fi
            done
        else
            for project in "${projects_dir}/${slug:0:200}"-*; do
                if [[ -e "$project" || -L "$project" ]]; then
                    project_dirs+=("$project")
                fi
            done
        fi
    done <<< "$projects_dirs"

    local transcripts_file
    make_temp_file transcripts_file || return 1
    local -a transcripts=()
    for project in "${project_dirs[@]}"; do
        [[ -d "$project" && -r "$project" && -x "$project" ]] || return 1
        # Every transcript below the project dir, sub-agent ones included; a dir that
        # cannot be searched fails the lookup
        find -P "$project" -name '*.jsonl' \( -type f -o -type l \) -print0 > "$transcripts_file" || return 1
        mapfile -d '' -t transcripts < "$transcripts_file"
        for transcript in "${transcripts[@]}"; do
            if [[ -n "$exclude_session" ]]; then
                case "${transcript#"${project}/"}" in
                    "${exclude_session}.jsonl"|"${exclude_session}/"*) continue ;;
                esac
            fi
            [[ -e "$transcript" ]] || continue
            [[ -f "$transcript" && -r "$transcript" ]] || return 1
            ts=$(tail -c 65536 -- "$transcript" | grep -a -o '"timestamp":"[^"]*"' | tail -n 1 | cut -d'"' -f4) || ts=""
            epoch=""
            if [[ -n "$ts" ]]; then
                epoch=$(date -d "$ts" +%s 2>/dev/null) || epoch=""
            fi
            if [[ ! "$epoch" =~ ^[0-9]+$ ]]; then
                epoch=$(stat -c '%Y' -- "$transcript") || return 1
            fi
            if (( epoch > newest )); then
                newest=$epoch
            fi
        done
    done
    echo "$newest"
}

#
# Keeping unversioned files in place across worktree removal and re-checkout
#
# These functions also run inside command substitutions, where bash turns errexit
# off, so every step that matters is checked explicitly.
#

# Message printed when the user interrupts a move between a worktree and its temp dir
_INTERRUPT_NOTE=""

# Print _INTERRUPT_NOTE on Ctrl+C / TERM for the rest of the (sub)shell, until clear_interrupt_note
# Usage: set_interrupt_note "message"
set_interrupt_note() {
    _INTERRUPT_NOTE="$1"
    trap 'warn "Interrupted. $_INTERRUPT_NOTE"; exit 130' INT TERM
}

clear_interrupt_note() {
    _INTERRUPT_NOTE=""
    trap - INT TERM
}

# NUL-delimited "./<rel>\t<size>" records of the given files (and symlinks) under
# a root, sorted. Paths that do not exist are left out, so comparing two
# manifests catches missing files as well as size differences.
# Usage: _manifest_of_paths <root> <rel_path>...
_manifest_of_paths() {
    local root="$1"
    shift
    [[ $# -gt 0 ]] || return 0
    # shellcheck disable=SC2016 # expanded by the inner bash
    (cd "$root" && printf './%s\0' "$@" \
        | xargs -0 -r bash -c 'find "$@" -maxdepth 0 \( -type f -o -type l \) -printf "%p\t%s\0" 2>/dev/null || true' _) \
        | sort -z
}

# NUL-delimited "./<rel>\t<size>" records of every file and symlink under a root, sorted
# Usage: _manifest_of_tree <root>
_manifest_of_tree() {
    (cd "$1" && find . -mindepth 1 \( -type f -o -type l \) -printf '%p\t%s\0') | sort -z
}

# Print which file each path is, NUL-delimited and sorted, to compare hard links with their
# originals: the inode of a file, the target of a symlink
# Usage: _identity_of_tree <root>; _identity_of_paths <root> <rel_path>...
_identity_of_tree() {
    (cd -- "$1" && find . -mindepth 1 \( -type f -printf '%p\t%D:%i\0' -o -type l -printf '%p\t%l\0' \)) | LC_ALL=C sort -z
}
_identity_of_paths() {
    local root="$1"
    shift
    # shellcheck disable=SC2016 # expanded by the inner bash
    (cd -- "$root" && printf './%s\0' "$@" \
        | xargs -0 -r bash -c 'find "$@" -maxdepth 0 \( -type f -printf "%p\t%D:%i\0" -o -type l -printf "%p\t%l\0" \)' _) \
        | LC_ALL=C sort -z
}

# True when <dst>/<rel> would be created inside <dst>: the deepest existing
# ancestor of its parent directory resolves inside <dst>, so no symlinked
# directory (e.g. one warmup copied from the main repo) leads the move elsewhere
# Usage: _dest_stays_inside <dst> <rel>
_dest_stays_inside() {
    local dst="$1" rel="$2" root ancestor resolved
    root=$(realpath -e -- "$dst") || return 1
    ancestor=$(dirname -- "${dst}/${rel}")
    while [[ ! -e "$ancestor" && ! -L "$ancestor" ]]; do
        ancestor=$(dirname -- "$ancestor")
    done
    resolved=$(realpath -e -- "$ancestor") || return 1
    [[ "$resolved" == "$root" || "$resolved" == "${root}/"* ]]
}

# Move every file and symlink from <src> into the same relative path under <dst>,
# never overwriting and never through a symlinked directory: an existing target,
# a destination resolving outside <dst>, or a move that leaves the source in place
# stops with an error. <skip_rel> is left in <src>. Directories stay behind, empty.
# Usage: _move_tree_into <src> <dst> [skip_rel]
_move_tree_into() {
    local src="$1" dst="$2" skip="${3:-}"
    local list rel rc=0
    make_temp_file list || return 1
    if ! (cd -- "$src" && find . -mindepth 1 \( -type f -o -type l \) -printf '%P\0') > "$list"; then
        warn "Cannot list everything in $src"
        rm -f -- "$list"
        return 1
    fi
    while IFS= read -r -d '' rel; do
        [[ "$rel" != "$skip" ]] || continue
        if ! _dest_stays_inside "$dst" "$rel"; then
            warn "Refusing to move ${rel}: its directory in $dst resolves outside of it"
            rc=1; break
        fi
        if ! mkdir -p -- "$(dirname -- "${dst}/${rel}")"; then
            rc=1; break
        fi
        if [[ -e "${dst}/${rel}" || -L "${dst}/${rel}" ]]; then
            warn "Refusing to overwrite ${dst}/${rel}"
            rc=1; break
        fi
        if ! mv -n -- "${src}/${rel}" "${dst}/${rel}" || [[ -e "${src}/${rel}" || -L "${src}/${rel}" ]] || [[ ! -e "${dst}/${rel}" && ! -L "${dst}/${rel}" ]]; then
            warn "Failed to move ${src}/${rel}"
            rc=1; break
        fi
    done < "$list"
    rm -f -- "$list"
    return "$rc"
}

# True when a directory tree holds no files, symlinks or other non-directories
# Usage: _tree_has_no_files <dir>
_tree_has_no_files() {
    local found
    found=$(find "$1" -mindepth 1 ! -type d -print -quit) || return 1
    [[ -z "$found" ]]
}

# Remove a directory tree that holds only empty directories, bottom-up with
# rmdir, which refuses any directory that still has content
# Usage: _rmdir_empty_tree <dir>
_rmdir_empty_tree() {
    local dir
    while IFS= read -r -d '' dir; do
        rmdir -- "$dir" || return 1
    done < <(find "$1" -depth -type d -print0)
    [[ ! -e "$1" ]]
}

# Move an archived worktree directory's content into a new temp dir next to it
# and remove the then-empty directory, so `git worktree add` can use the path.
# The marker moves last, so an interrupted stash leaves the dir protected from
# orphan cleanup. Prints the temp dir path.
# Usage: stash_archived_worktree_dir <dir>
stash_archived_worktree_dir() {
    local dir="$1"
    local tmp before
    tmp=$(mktemp -d "$(dirname "$dir")/.worktree-restore.XXXXXX") || die "Failed to create a temp dir next to $dir"
    make_temp_file before || die "Failed to create a temp file"
    _manifest_of_tree "$dir" > "$before" || die "Cannot list the archived files in $dir; nothing was moved"

    _move_tree_into "$dir" "$tmp" "$WORKTREE_ARCHIVED_MARKER" \
        || die "Moving the archived files aside failed; the moved ones are in $tmp, the rest are still in $dir"
    if ! mv -n -- "${dir}/${WORKTREE_ARCHIVED_MARKER}" "${tmp}/${WORKTREE_ARCHIVED_MARKER}" || [[ -e "${dir}/${WORKTREE_ARCHIVED_MARKER}" ]]; then
        die "Moving ${WORKTREE_ARCHIVED_MARKER} aside failed; the archived files are in $tmp"
    fi
    cmp -s "$before" <(_manifest_of_tree "$tmp") || die "The archived files moved aside do not match the originals; they are in $tmp"
    rm -f -- "$before"
    _rmdir_empty_tree "$dir" || die "$dir is not empty after moving its files aside; moved files are in $tmp"

    echo "$tmp"
}

# Undo stash_archived_worktree_dir: recreate <dir> (it must be missing or empty),
# move the marker back first, then the files, and verify. Returns non-zero, with
# the files left in <tmp>, when any step fails.
# Usage: unstash_archived_worktree_dir <tmp> <dir>
unstash_archived_worktree_dir() {
    local tmp="$1" dir="$2" before
    if [[ -e "$dir" || -L "$dir" ]]; then
        [[ -d "$dir" && ! -L "$dir" && -z "$(ls -A -- "$dir")" ]] || return 1
    else
        mkdir -p -- "$dir" || return 1
    fi
    make_temp_file before || return 1
    _manifest_of_tree "$tmp" > "$before" || return 1
    if ! mv -n -- "${tmp}/${WORKTREE_ARCHIVED_MARKER}" "${dir}/${WORKTREE_ARCHIVED_MARKER}" || [[ -e "${tmp}/${WORKTREE_ARCHIVED_MARKER}" ]]; then
        return 1
    fi
    _move_tree_into "$tmp" "$dir" || return 1
    cmp -s "$before" <(_manifest_of_tree "$dir") || return 1
    rm -f -- "$before"
    _tree_has_no_files "$tmp" || return 1
    _rmdir_empty_tree "$tmp"
}

# Move archived files from <tmp> back into a freshly checked-out worktree, before
# warmup runs. A file git checked out at the same path is never overwritten: an
# identical archived copy is deleted, a different one is kept next to it as
# <name>.archived. Every moved file is verified at its destination
# (path and size), and the temp dir is deleted only when it holds no file at all
# any more; on any mismatch the temp dir stays and the script stops.
# Usage: restore_archived_worktree_files <tmp> <worktree_path> <git_root>
restore_archived_worktree_files() {
    local tmp="$1" worktree_path="$2" git_root="$3"
    local expected list
    make_temp_file expected || die "Failed to create a temp file; archived files are in $tmp"
    make_temp_file list || die "Failed to create a temp file; archived files are in $tmp"
    (cd -- "$tmp" && find . -mindepth 1 \( -type f -o -type l \) -printf '%P\0') > "$list" \
        || die "Cannot list the archived files in $tmp; nothing was restored"

    local -a dest_rels=()
    local -a conflicts=()
    local dropped=0
    local rel dest size
    while IFS= read -r -d '' rel; do
        [[ "$rel" != "$WORKTREE_ARCHIVED_MARKER" ]] || continue
        size=$(stat -c '%s' -- "${tmp}/${rel}") || die "Failed to read ${tmp}/${rel}; archived files are in $tmp"
        dest="$rel"

        if [[ -e "${worktree_path}/${rel}" || -L "${worktree_path}/${rel}" ]]; then
            if [[ ! -L "${tmp}/${rel}" && ! -L "${worktree_path}/${rel}" ]] && cmp -s -- "${tmp}/${rel}" "${worktree_path}/${rel}"; then
                # Identical to the checked-out file: the archived copy carries nothing more
                rm -f -- "${tmp}/${rel}" || die "Failed to drop ${tmp}/${rel}; archived files are in $tmp"
                dropped=$((dropped + 1))
                continue
            fi
            dest="${rel}.archived"
            conflicts+=("$rel")
            if [[ -e "${worktree_path}/${dest}" || -L "${worktree_path}/${dest}" ]]; then
                die "Both ${worktree_path}/${rel} and ${dest} exist; archived files are in $tmp"
            fi
        fi

        _dest_stays_inside "$worktree_path" "$dest" \
            || die "The directory of $dest resolves outside of $worktree_path; archived files are in $tmp"
        mkdir -p -- "$(dirname -- "${worktree_path}/${dest}")" || die "mkdir failed; archived files are in $tmp"
        if ! mv -n -- "${tmp}/${rel}" "${worktree_path}/${dest}" || [[ -e "${tmp}/${rel}" || -L "${tmp}/${rel}" ]]; then
            die "Moving $rel back failed; archived files are in $tmp"
        fi
        dest_rels+=("$dest")
        printf './%s\t%s\0' "$dest" "$size" >> "$expected"
    done < "$list"

    if ! cmp -s <(sort -z "$expected") <(_manifest_of_paths "$worktree_path" "${dest_rels[@]}"); then
        die "Restored files do not match the archived copies; the remaining archived files are in $tmp"
    fi
    rm -f -- "${tmp}/${WORKTREE_ARCHIVED_MARKER}" || die "Failed to drop the marker in $tmp"
    _tree_has_no_files "$tmp" || die "Files were left behind in $tmp after restoring; check it before deleting"
    rm -f -- "$expected" "$list"

    safe_rm_rf "$tmp" "$(dirname "$tmp")" "$git_root" "$worktree_path"

    print_green "Restored ${#dest_rels[@]} archived unversioned files (${dropped} identical to the checkout were dropped)" >&2
    local conflict
    for conflict in "${conflicts[@]}"; do
        warn "Kept the checked-out ${conflict}; the archived version is ${conflict}.archived"
    done
}

# Create a worktree for a branch
# Usage: create_worktree "branch-name" [git_root_dir]
# Creates worktree at <project>/.worktrees/<sanitized-branch-name>, or reuses an
# archived worktree dir at that path (or the legacy one) and restores its files
create_worktree() {
    local branch_name="$1"
    local git_root="${2:-$(get_main_repo_root)}"
    local worktrees_dir
    local dirname
    local worktree_path

    worktrees_dir=$(get_worktrees_dir "$git_root")
    dirname=$(sanitize_worktree_dirname "$branch_name")
    worktree_path="${worktrees_dir}/${dirname}"

    # Create worktrees directory if it doesn't exist
    if [[ ! -d "$worktrees_dir" ]]; then
        mkdir -p "$worktrees_dir"
        print_green "Created worktrees directory: $worktrees_dir" >&2
    fi

    # A worktree removed with its unversioned files kept is re-checked out at its
    # original path (Claude sessions are keyed by it), legacy location included
    local legacy_path
    legacy_path="$(get_legacy_worktrees_dir "$git_root")/${dirname}"
    if [[ -f "${legacy_path}/${WORKTREE_ARCHIVED_MARKER}" ]] && [[ ! -L "$legacy_path" ]]; then
        worktree_path="$legacy_path"
    fi

    # An interrupted keep or restore leaves kept files in a hidden temp dir next to
    # the worktree, possibly with no marker left at the worktree path; say so, but
    # never restore from it automatically (it does not record whose files it holds)
    local leftover leftovers_dir
    for leftovers_dir in "$worktrees_dir" "$(get_legacy_worktrees_dir "$git_root")"; do
        for leftover in "$leftovers_dir"/.worktree-keep.* "$leftovers_dir"/.worktree-restore.*; do
            [[ -d "$leftover" && ! -L "$leftover" ]] || continue
            warn "Leftover temp dir from an interrupted git wt-cleanup or git wt, it may hold kept files of this or another worktree (not restored automatically): $leftover"
        done
    done

    local archived_tmp=""
    if [[ -f "${worktree_path}/${WORKTREE_ARCHIVED_MARKER}" ]] && [[ ! -L "$worktree_path" ]]; then
        # A live worktree with a stray marker must never be dismantled
        if [[ -e "${worktree_path}/.git" || -L "${worktree_path}/.git" ]]; then
            die "$worktree_path is a git worktree but has ${WORKTREE_ARCHIVED_MARKER}; delete the marker by hand if it is stale"
        fi
        # Different branches can sanitize to the same dir name
        local archived_branch
        archived_branch=$(awk 'sub(/^branch: /, "") { print; exit }' "${worktree_path}/${WORKTREE_ARCHIVED_MARKER}")
        if [[ "$archived_branch" != "$branch_name" ]]; then
            die "$worktree_path holds the kept files of branch '${archived_branch}', not '${branch_name}'; move it away first, or edit the branch: line of its ${WORKTREE_ARCHIVED_MARKER} if it belongs to '${branch_name}'"
        fi

        print_yellow "Re-checking out into an archived worktree dir, its kept files will be restored:" >&2
        sed 's/^/  /' "${worktree_path}/${WORKTREE_ARCHIVED_MARKER}" >&2
        set_interrupt_note "The archived files of $worktree_path may be in $(dirname "$worktree_path")/.worktree-restore.*"
        archived_tmp=$(stash_archived_worktree_dir "$worktree_path") || die "Moving the archived files aside failed (see above)"
        set_interrupt_note "The archived files of $worktree_path are in $archived_tmp"
    elif [[ -e "$worktree_path" || -L "$worktree_path" ]]; then
        die "Worktree already exists: $worktree_path"
    fi

    # Create the worktree (redirect output to stderr so it doesn't mix with return value)
    if ! git worktree add "$worktree_path" "$branch_name" >&2; then
        if [[ -n "$archived_tmp" ]]; then
            if unstash_archived_worktree_dir "$archived_tmp" "$worktree_path"; then
                die "git worktree add failed; the archived dir $worktree_path is back as it was"
            fi
            die "git worktree add failed, and putting the archived files back failed too; they are in $archived_tmp"
        fi
        die "git worktree add failed"
    fi

    # Bring back the archived files before warmup: the worktree's own copy of a
    # gitignored file (e.g. .claude/settings.local.json) wins over the main repo's,
    # and only a file git checked out makes the archived one a .archived
    if [[ -n "$archived_tmp" ]]; then
        restore_archived_worktree_files "$archived_tmp" "$worktree_path" "$git_root"
        clear_interrupt_note
    fi

    # Warm up the worktree with gitignored files from main repo (never overwrites)
    warmup_worktree "$worktree_path" "$git_root"

    # Propagate mise trust if the source repo's config is trusted
    maybe_propagate_mise_trust "$git_root" "$worktree_path"

    # Propagate Claude Code trust/config from the source repo
    maybe_propagate_claude_trust "$git_root" "$worktree_path"

    echo "$worktree_path"
}

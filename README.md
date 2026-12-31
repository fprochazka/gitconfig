# My opinionated gitconfig

## Installation

```bash
cd ~/.config
git clone git@github.com:fprochazka/gitconfig.git
```

Include configs using a `~/.gitconfig`

```.gitconfig
[include]
    path = /home/fprochazka/.config/gitconfig/config/main.gitconfig

[user]
    name = your-name
    email = your-email
    signingkey = 123456789123456798123456789

[init]
    defaultBranch = main

[includeIf "gitdir:/home/fprochazka/devel/my-company/"]
    path = /home/fprochazka/devel/my-company/.gitconfig
```

### Installation of `diff-highlight`

1. `git clone git@github.com:git/git.git`
2. `cd git/contrib/diff-highlight`
3. `make`
4. `sudo mv diff-highlight /usr/local/bin/diff-highlight`

### Issue Tracking Configuration

To use `git issue-branch` and `git issue-mr` commands, configure your issue tracking system:

```gitconfig
[issue-tracking]
    system = linear                    # Supported: linear (more coming)
    linearToken = lin_api_xxxxxxxxxx   # Or use LINEAR_API_TOKEN env var
```

Per-company configuration works via `includeIf`:

```gitconfig
# In /home/user/devel/my-company/.gitconfig
[issue-tracking]
    linearToken = lin_api_company_token
```

### Claude Code plugin

The repository is also a Claude Code plugin marketplace with one plugin, `fprochazka-gitconfig`. Its skills teach a coding agent the worktree and ticket-branch commands, the defaults of this gitconfig that break usual git commands, and `git libs-clone`:

```bash
claude plugin marketplace add fprochazka/gitconfig --scope user
claude plugin install fprochazka-gitconfig@fprochazka-gitconfig --scope user
```

See [its README](coding-agent-plugins/claude-code/README.md).

## Custom Git Commands

This gitconfig provides many custom git commands and aliases for enhanced productivity:

### Project Initialization
- **`git start`** - Initialize repository with an initial empty commit

### Branch History & Information
- **`git h`** - Print history of current branch without pager (useful for terminal output)
- **`git get-main-branch`** - Auto-detect main branch name (`master` or `main`)
- **`git get-main-upstream-branch`** - Get tracking branch of main (fails if not configured)
- **`git get-main-ref-for-rebase`** - Get tracking branch of main (falls back to local main)
- **`git get-current-branch`** - Get current branch name, even during rebase

### Work-in-Progress Management
- **`git wip`** - Stage all changes and commit as "WIP [ci skip]"
- **`git unwip`** - Undo the last WIP commit (reset HEAD~1)

### Smart Commit Operations
- **`git cif`** - Commit as fixup to the latest non-fixup commit
- **`git cifi`** - Interactive fixup commit selection
- **`git slurp`** - Move staged changes to previous commit (amend with unstaging)
- **`git aiu`** - Track AI usage in commits by managing author and Co-authored-by metadata

### Branch Management & Cleanup
- **`git com`** - Checkout main branch, pull, and also run `git cleanup`
- **`git cleanup`** - Fetch all remotes, prune, and drop merged/gone branches
- **`git branches-gc [--merged] [--gone] [--drop]`** - List/delete stale branches (merged or gone), excludes worktree branches and merged branches ahead of their remote copy; a failed deletion is reported and skipped

### Stacked Branch Workflows
- **`git branches-stacked-list`** - List branches containing commits from current branch
- **`git fpush-stack`** - Force-push all branches updated by rebase --update-refs

### Advanced Operations
- **`git up`** - Stash changes, fetch, and pull from upstream
- **`git pu`** - Run `up` command then push main branch to upstream
- **`git permission-reset`** - Reset file permissions to match repository

### File & Content Search
- **`git find <pattern>`** - Find files in repository by name pattern
- **`git cf <commit>`** - Show files changed in a commit

### Repository Management
- **`git list-repos [dir]`** - List all git repositories as relative paths (does not descend into repos, follows no symlinked directory, and skips linked worktrees and submodule checkouts, whose `.git` is a file)
- **`git sync-all-repos [dir]`** - Recursively sync all git repositories in directory, found the same way as `git list-repos`
- **`git gitlab-clone-all`** - Clone all repositories from a GitLab group (uses `glab` CLI for auth)
- **`git github-clone-all --org=ORG`** - Clone all repositories from a GitHub organization including wikis (uses `gh` CLI for auth)
- **`git libs-clone <url>`** - Clone a repository into libs directory organized by `<hostname>/<path>` (configurable via `clone.libs-dir`, default `~/devel/libs`)
- **`git remote-host-provider [remote]`** - Detect if remote is GitHub or GitLab (cached)
- **`git upstream-info [--name-only]`** - Show if origin is a fork and what the parent repo is

### Merge/Pull Request Operations
- **`git mr-status [branch]`** - Show MR/PR status for current branch (GitLab and GitHub)
- **`git pr-status [branch]`** - Alias for `mr-status`
- **`git get-branch-mr-id [branch]`** - Get cached MR/PR ID from git config (`branch.<name>.gitlab-mr-id` or `github-pr-id`)

### Issue Tracking Integration
- **`git issue-branch <issue-id>`** - Create or checkout a branch for an issue (e.g., `fp/ENG-123-fix-login-bug`)
- **`git issue-branch -w <issue-id>`** - Same as above but creates a git worktree at `<project>/.worktrees/<branch-dir>`
- **`git issue-mr [issue-id]`** - Push branch and create GitLab MR / GitHub PR with issue title

These commands integrate with issue tracking systems (currently Linear) to:
- Fetch issue title for branch naming and MR/PR titles
- Auto-detect GitLab vs GitHub and use appropriate CLI (`glab` / `gh`)
- Check for existing open MR/PR before creating duplicates
- Create as draft with "remove source branch after merge" and auto-assign to you

### Worktree Management
- **`git wt <branch>`** - Checkout branch into a worktree (like `git checkout` but for worktrees, doesn't touch current workdir)
- **`git wt -b <branch>`** - Create new branch and checkout into a worktree
- **`git wt-cleanup`** - Interactive worktree removal with branch info (upstream status, commit message). A worktree with unversioned files worth keeping (e.g. `.claude/` plans) can be removed with those files kept at their original path; the dir gets a `.worktree-archived` marker, orphan cleanup skips it, and a later `git wt <branch>` checks out into it again and restores the files (a checked-out file is never overwritten, the archived one is kept as `<name>.archived`). Kept files are hard-linked during the removal, so a worktree whose kept files belong to another user (e.g. written by docker as root), or with a mount inside it, is refused; so is one with files worth keeping inside a git repository
- **`git wt-cleanup`** counts an unversioned file as worth keeping unless it is build output, one of the few files an IDE writes again from the build files (`*.iml`, `.project`, `.classpath`, and in a nested `.idea/` `modules.xml`, `compiler.xml`, `gradle.xml`, `misc.xml`, `jarRepositories.xml` and imported libraries), or an identical copy of the same path in the main checkout that is not build output there. The `.idea/` at the root of the worktree goes with it too: `git wt` copies it from the main checkout, whose own `.idea/` is never touched. **What git does not track in it is lost, shelved changes and run configurations made only in the worktree included.** A changed tracked file in it, a git repository in it, an `.idea` that is a symlink elsewhere, a nested `.idea/` and the one of a submodule still count as worth keeping. Directories only a tool creates (`node_modules`, `.gradle`, `.venv`, `__pycache__`, `.next`, …) are build output. `build`, `coverage`, `dist`, `out` and `target` are build output only when git ignores them and a tracked build file of a tool that writes a directory of that name lies beside them:

  | Directory | Build file beside it |
  |---|---|
  | `build` | `build.gradle`, `settings.gradle` (or `.kts`), `package.json`, `pyproject.toml`, `setup.py` |
  | `coverage` | `package.json` |
  | `dist` | `package.json`, `pyproject.toml`, `setup.py` |
  | `out` | `next.config.js`, `.mjs` or `.ts` |
  | `target` | `pom.xml`, `Cargo.toml`, `build.sbt` |

  Nothing inside another directory that git ignores, or that holds no tracked file, is build output, whatever its name: `data/renders/out` stays. `data/*` with an exception for one tracked file counts like `data/`. A symlink, a directory with tracked files and anything that cannot be read count as worth keeping too
- **`git wt-cleanup`** does not remove a worktree, also not with `--force`, when the `.idea/` of the main checkout or of another worktree links into it, or when that cannot be told, for example because a registered worktree is missing: repair that one, or run `git worktree prune`. The message names the link or the checkout. Links from a checkout that git does not list for this repository, such as a second clone, are not seen
- **`git wt-cleanup`** then `3 7 12-40` - Remove several worktrees at once; the selection is validated and confirmed once, and the keep-files prompt accepts `a` (yes for all)
- **`git wt-cleanup`** refuses up front, before touching anything, to remove a locked worktree or one with a directory you cannot write, read or search (git would otherwise stop halfway)
- **`git wt-cleanup -l`** - Only print the worktree list; each entry shows its unversioned files worth keeping (count, newest) and its Claude Code sessions (count, last), `--no-signals` skips that scan
- **`git wt-cleanup`** shows every MR/PR of the removed worktree's branch and deletes a branch git history calls unmerged when one of its MRs/PRs into the main branch is merged and the branch has no commit beyond that MR's head (squash and rebase merges); an open MR/PR, a failed lookup, or commits that the branch's remote copy (existing push destination, else existing upstream) lacks never count as merged
- **`git wt-cleanup`** from inside a worktree cleans it up only when its branch is merged into the main branch (git history, or a merged MR/PR into it whose head contains the branch tip, no MR/PR still open, and not ahead of its remote copy: the push destination when that remote-tracking branch exists, otherwise the still existing upstream); otherwise it stops before touching anything. **`--force`** overrides only that refusal (the branch is then kept); every other safety stop still applies
- **`git wt-cleanup`** removes a worktree with submodules (which git refuses without `--force`) only after checking every submodule recursively: its working tree is this directory; clean status, no untracked files, ignored files only build output without a repository inside; nothing in progress, no stash, no assume-unchanged or skip-worktree files, no linked worktrees of the submodule repo; every commit reachable from its refs and HEAD is on a remote-tracking ref or on a ref its remote has by the same name and object (asked with `git ls-remote` only when needed; what is left is refused by name, a shallow clone that cannot be verified is refused); a gitlink dir that is not a checked-out submodule is empty; no deinitialized submodule git dir is left. `--yes-safe` then forces the removal, interactively the force question shows the result first
- **`git wt-cleanup --yes-safe`** - From inside a worktree: clean it up without questions (remove it, keep its unversioned files in place, keep an unmerged branch, skip orphaned directories); any safety question (unsaved changes, recently written files, git refusing a plain removal) stops the run instead of being answered; it also refuses a worktree with Claude session activity in the last 24 hours (the last timestamp in its session transcripts), which `--force` does not override. Run from a Claude Code session, that session's own transcripts and those of its sub-agents (`CLAUDE_CODE_SESSION_ID`) do not count, so a session can clean up its own worktree but not one another session works in; when no other session was active there, recently written files count as the session's own and do not stop the run
- **`git wt-cleanup -n`** - Dry run: print every removal and move instead of doing it (orphaned directories, worktrees, branches)
- **`git wt-clean-builds [--stale-days N] [--all-worktrees] [--exclude DIR] [--apply] [-q]`** - Remove build output (`node_modules`, `build`, `target`, `.gradle`, `dist`, `.venv` at any depth) from the current checkout, or with `--all-worktrees` from the main checkout and every worktree, when nobody touched it for `--stale-days` days (default 30). Dry run unless `--apply`. A checkout is stale when the newest of its HEAD commit date, HEAD reflog entry, index mtime, newest non-ignored file mtime and last Claude Code session activity is older than that; a signal it cannot read counts as just now, and a checkout a running Claude Code session works in (`cc-session-tools list-active`) is skipped. Only directories that are build output by the rule of `git wt-cleanup` above, that git ignores, and that hold no tracked file, no git repository and no mount go, each through `safe_rm_rf`; one that only has the name of build output (no tracked build file beside it, or inside an ignored or untracked directory such as `vendor/` or `data/`) stays and is listed as "left alone" with its size, also with `-q`; one you cannot delete completely (files a container wrote as root) is checked up front and listed as skipped with the `sudo chown -R` (and `chmod -R u+rwX`) command that would hand it back, never half-removed; nested repositories and other worktrees are left alone, as are checkouts whose work tree lies elsewhere (`core.worktree`). It never runs `gradlew clean` or `mvn clean` and never touches `~/.m2`, `~/.gradle` or other dependency caches, so a rebuild stays fast. `--exclude DIR` (repeatable) leaves the checkouts at or below a directory alone

### Other aliases & shortcuts

See [config/aliases.gitconfig](https://github.com/fprochazka/gitconfig/blob/master/config/aliases.gitconfig)

## Development

### Linting

Run `shellcheck` on all scripts:

```bash
make lint        # Check with warning severity
make lint-all    # Check with style severity (stricter)
```

### Testing

```bash
make test         # Bash syntax check on all scripts
make test-help    # Verify all scripts respond to --help
make test-cleanup # Run git wt-cleanup and git wt-clean-builds against throwaway repositories
```

### Requirements

- [shellcheck](https://github.com/koalaman/shellcheck) - Install via `apt install shellcheck` or `brew install shellcheck`

### Private identifiers in commits

These commands run against real repositories, issue trackers and GitLab instances, so docs and examples use placeholder names such as `my-company` and `gitlab.example.com`. [forbidden-patterns-git-hook](https://github.com/fprochazka/forbidden-patterns-git-hook) can refuse commits that contain the real ones.

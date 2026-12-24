# pushAllKernels.sh — design notes

Notes for (re)producing `pushAllKernels.sh`, the script that pushes every kernel repo/branch pair
listed in `file_listing_repos_and_branches_for_Kernel.md`.

## Purpose

After the CVE commits have been added and cherry-picked to all the kernel branches, push them all
in one go, safely: check first that every repo is ready, pull and rebase, show what will be pushed,
then push.

Where it fits:

1. `./check_cve_commits.sh` — the CVE commits match across the branches.
2. `./commitChangesList.sh` — writes `commitChangesList.txt` (pushed_commit → local_commit per pair).
3. `./pushAllKernels.sh` — pushes the kernel branches.
4. `./update_yocto_srcrev.sh` — moves the Yocto recipes' `SRCREV` to the pushed commits.

## Requirements (as given by the user)

1. Switch to every repo and branch of `file_listing_repos_and_branches_for_Kernel.md`.
2. For each of them:
   - check with `git status` that it is ready to be pushed: everything staged has been committed,
     and there are no pending operations such as a cherry-pick;
   - `git switch` to the branch;
   - `git pull --rebase`;
   - `git push`.
3. Name it `pushAllKernels.sh`, and write this md file to reproduce it.
4. After each push, before the next `git switch`, prompt the user (added later).

## Design choices

- **Pair list:** read from the table of `file_listing_repos_and_branches_for_Kernel.md` with the
  same `sed` pattern used by the other scripts
  (`` | <n> | `<repo>` | `<branch>` | ``, repo paths relative to the script's folder).
  `CVE_LIST_MD` overrides the file (for testing).
- **Readiness check first, for all repos:** before anything is switched, every repo must have:
  - nothing staged (`git diff --cached --quiet`) and no modified tracked files (`git diff --quiet`);
  - no operation in progress: `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `sequencer`,
    `rebase-merge`, `rebase-apply`, `BISECT_LOG` (found with `git rev-parse --git-path`);
  - each listed branch must exist locally and have an upstream (`<branch>@{upstream}`).
  If anything fails, it exits with 2 and nothing is switched, pulled or pushed.
  Untracked files are ignored: they are not pushed and do not block a switch unless they clash.
- **Switch, pull:** `git switch <branch>`, then `git pull --rebase`. If the pull fails and a rebase
  is left in progress (conflict), `git rebase --abort` puts the branch back as before the pull;
  that pair is not pushed, and the script goes on with the next pair.
- **What is pushed:** after the pull, `git log --oneline <upstream>..HEAD` is shown with the
  count. Nothing ahead → "nothing to push", no push.
- **commitChangesList.txt check:** if the pair is in `commitChangesList.txt` (`COMMIT_LIST` overrides
  the path) and its `local_commit` differs from `HEAD` after the pull, it warns. When origin had
  moved, `git pull --rebase` re-creates the local commits with new hashes, so the file (and
  `update_yocto_srcrev.sh`, which pins `local_commit`) would point to commits that are not on
  origin: run `commitChangesList.sh` again before `update_yocto_srcrev.sh`.
  (Not asked by the user; added because the scripts are used in sequence.)
- **Confirmation:** every push is asked (`Push N commit(s) of <repo> <branch> to <upstream>? [y/N]`);
  `-y` asks nothing: it pushes and goes on after each push.
  (Not asked by the user; added because a push cannot be undone easily.)
  Answers are read from stdin, so tests can pipe them in.
- **Go on after a push:** after each push (also a failed one), before switching to the next pair,
  it asks `Go on with the next pair (<repo> <branch>)? (no = stop here) [y/N]`. No (the default) →
  stop at once: the remaining pairs are listed as `NOT DONE: stopped before it`, the repos are
  switched back, exit 3. Not asked after the last pair, nor when nothing was pushed (nothing to
  push, push declined, pull failed).
- **Push:** plain `git push` (the branch's upstream, with the default `push.default=simple`).
  Never `--force`.
- **Dry run `-n`:** only the readiness check, then per pair the commits ahead of / behind the
  upstream as last fetched; no switch, no pull, no push.
- **Restore:** at the end (also on error or Ctrl-C, via `trap … EXIT`) every repo is switched back
  to the branch (or detached commit) it was on.
- **Summary:** one line per pair at the end: pushed N commit(s) (and the new head), nothing to
  push, or NOT PUSHED with the reason.

## Exit status

0 every pair pushed or with nothing to push; 1 some pair not pushed (switch/pull/push failed or
push declined); 2 usage/setup error or a repo not ready (nothing was done); 3 stopped by the user
at the "go on" question after a push.

## Testing

Only on throwaway repos with their own bare "origin" (never on the real kernel trees), with
4 pairs: a branch 2 commits ahead; a branch 1 ahead whose origin had moved (clean rebase) and
listed in a test `commitChangesList.txt`; a branch with nothing to push; a branch whose local
commit conflicts with origin.

- A staged file in one repo → "not ready", exit 2, nothing done.
- `-n` → commits ahead/behind per pair, nothing changed.
- Real run (answers: yes, no): the first branch pushed (origin updated); the rebased branch showed
  the `commitChangesList.txt` warning and was not pushed (declined); "nothing to push" for the
  third; the conflicting rebase aborted and not pushed (branch unchanged, tree clean); summary
  printed, exit 1, original branch restored.
- "Go on" question, on fresh repos with 3 pairs each 1 commit ahead:
  push = y, go on = n → first pair pushed, the other two `NOT DONE` and untouched on origin, exit 3;
  all y → all three pushed, exit 0; `-y` with nothing left → three "nothing to push", exit 0.

Note: the scratchpad folder used for the tests does not allow running files directly, so the
script was run with `bash ./pushAllKernels.sh`.

## Moving it to another project

Change at the top of the script `LIST_MD` (the repo/branch table) and `COMMIT_LIST` (the commit
list to compare with, optional: if missing the check is skipped). Repos are found relative to the
script's folder.

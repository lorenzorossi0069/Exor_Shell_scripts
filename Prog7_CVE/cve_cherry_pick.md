# cve_cherry_pick.sh — design notes

Notes for (re)producing `cve_cherry_pick.sh`, the interactive script that cherry-picks a CVE
commit from one repo/branch to the other repos/branches of the Exor kernel trees.

## Purpose

Propagate one CVE fix (a `BSP-<id> CVE-<yyyy>-<nnnnn> …` commit) from the repo/branch where it
was made to the other repo/branch pairs, without picking it twice, and keeping the commit
message identical so that `check_cve_commits.sh` sees the same message everywhere.

## Requirements (as given by the user)

1. **Source repo and branch** are asked for. If not given, the current ones are used (the repo
   containing the current folder, and its checked-out branch).
2. **Commit ID** is asked for. If not given, the last commit of the source branch is used.
3. **Target repo and branch** are asked for, listing the options with `git branch`. The known
   targets are the repo/branch pairs in `file_listing_repos_and_branches_for_Kernel.md`.
4. **Move to the target repo and `git switch`** to the target branch.
5. **If the target repo differs from the source repo, `git fetch` the remote** pointing to the
   source (the user named `virtLKE`, see below).
6. **Duplicate check:** if the target already has a commit whose message begins with the same
   `BSP-XXXXX CVE-YYYY-ZZZZZ`, exit saying **"commit already found in target repo!"**.
7. Otherwise **`git cherry-pick`** the source commit.
8. **At the end, show the git log of the last commit** (`git log --oneline -1`), to show it has
   been added.
9. **Only the listed repos.** Source and target repos can only be those in
   `file_listing_repos_and_branches_for_Kernel.md`. Any local branch of those repos is accepted.

## Flow

1. Read the repo/branch pairs from the table in `file_listing_repos_and_branches_for_Kernel.md`
   (lines like ``| 1 | `lke` | `ti-rt-linux-5.10.y_pgd_ca` |``).
2. **Source:** show the listed repos and ask for one (name or path; a bare name is looked up from
   the current folder, then in the workspace). Stop if it is not a listed repo; the current repo
   is the default only if it is listed. Then list `git branch` and ask for the branch.
3. **Commit:** show the last 5 commits of the source branch, ask for the commit ID. Stop if:
   - the commit doesn't exist,
   - its subject doesn't start with `BSP-<id> CVE-<yyyy>-<nnnnn>`,
   - it is a merge commit (would need `-m`).
   Warn (but continue) if it is not on the source branch.
4. **Target menu:** the known pairs minus the source pair, numbered, plus:
   - `a` — all of them,
   - `o` — another branch of a listed repo; asks for the repo (an unlisted one is refused and
     the menu is asked again), lists its `git branch` and asks for the branch.
5. **Confirmation:** show the commit and the targets, ask `Proceed? (y/N)`. Nothing is changed
   before this.
6. **For each target:**
   1. refuse if the repo is busy (see Safety),
   2. `git switch` to the target branch, if not already on it,
   3. if it is a different repo: find the remote pointing to the source repo and `git fetch` it;
      check that the commit is now available,
   4. duplicate check on the target branch → "commit already found in target repo!",
   5. `git cherry-pick <sha>`,
   6. `git log --oneline -1`.
7. With more than one target, print a summary: `picked` / `already` / `error` per target.

## Design choices

- **Duplicate check is on the target *branch*, not the whole repo.** The user asked for "target
  repo", but checking the whole repo would block picking a commit to `lke:ti-rt-linux-5.10.y`
  when it is already on `lke:ti-rt-linux-5.10.y_pgd_ca`. The match is the subject starting with
  exactly `BSP-<id> CVE-<id>` followed by a space or end of line (so `CVE-2026-1` does not match
  `CVE-2026-12`). Search: `git log --format='%h %s' -F --grep=<prefix> <branch>`, then an
  anchored `grep -E`.
- **Listed repos are compared by real folder** (`resolve_listed_repo`: the repo's top-level folder
  against `<workspace>/<repo>` with `pwd -P`), so a path is accepted as well as a name, and another
  repo that only has the same name is refused.
- **Remote lookup instead of a fixed `virtLKE`.** The actual remotes are `imx6linux` → `virtLKE`
  and `stm32_linux` → `virtLKE` (both `../lke/`); `lke` has none. So `virtLKE` only works when the
  source is `lke`. The script uses whichever remote of the target resolves to the source repo
  folder (compared with `pwd -P`). If none exists it **asks** before running `git remote add`,
  suggesting `virtLKE` / `virtIMX` / `virtSTM32` and `../<repo>/`.
- **No `cherry-pick -x`:** the message is copied unchanged, so `check_cve_commits.sh` finds
  identical messages across trees.
- **Quiet cherry-pick:** git's output is captured and shown **only if the cherry-pick fails**
  (conflict details and `--continue` / `--skip` / `--abort` hints). On success only the
  `git log --oneline -1` line is shown.
- **With `a` (all targets):** "already found" skips that target and continues; a failed
  cherry-pick **stops** the loop (that repo is left in the cherry-pick state to resolve).
  With a single target the script just exits after the message.
- **Repos are not switched back:** each target is left on its target branch so the result can be
  inspected.
- **Exit status:** `0` all picked, `1` something already found or failed, `2` input error.

## Safety rules

- Nothing is changed before the `Proceed? (y/N)` confirmation (default: No).
- A target repo is refused (not switched) if it has uncommitted changes to tracked files, or a
  `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `sequencer`, `rebase-merge`, `rebase-apply`
  in progress. (`git rev-parse --git-path` is relative to the repo: test it from inside the repo.)
- A new remote is added only after an explicit `y`.
- It never pushes, resets or rewrites history.

## Known limitations

- A **"mark affected code"** commit (`BSP-x CVE-y mark affected code`) on the target counts as
  "already found", so the real fix with the same BSP/CVE would not be picked automatically.
- Only the first `BSP-… CVE-…` prefix of the subject is used.

## Usage

```sh
cd ~/WS_1TB/CVE/lke && ../cve_cherry_pick.sh     # source defaults to lke and its current branch
~/WS_1TB/CVE/cve_cherry_pick.sh -h               # help
```

Example of a session (illustrative; answers after the prompts, empty = default):

```
Repos (from file_listing_repos_and_branches_for_Kernel.md): lke imx6linux stm32_linux
Source repo (name or path) [lke]:
Source branch [ti-rt-linux-5.10.y_pgd_ca]:
Commit ID to cherry-pick [c5ff3cc509]:
Choose target: a
Proceed? (y/N) [N]: y

==> imx6linux:lf-5.10.y
git fetch virtLKE
git cherry-pick c5ff3cc509
<new sha> BSP-21589 CVE-2026-31637 rxrpc: reject undecryptable rxkad response tickets
...
```

For testing, `CVE_WS` (workspace folder) and `CVE_LIST_MD` (table file) can be set to point to
throwaway repos instead of the real trees.

## Related files

- `file_listing_repos_and_branches_for_Kernel.md` — the known repo/branch pairs (read by this script); the
  only repos accepted as source or target.
- `check_cve_commits.sh` / `check_cve_commits.md` — check that the CVE commits match afterwards.

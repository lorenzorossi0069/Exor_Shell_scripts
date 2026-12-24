# check_cve_commits.sh — design notes

Notes for (re)producing `check_cve_commits.sh`, the script that checks that the CVE
commits are consistent across the Exor kernel trees and branches.

## Purpose

Compare the last **N** commits of several repo/branch pairs and report any inconsistency.
The goal is to confirm that every CVE fix has landed on all the branches it should be on,
with the same commit message and in the same order.

By default the script only reads history (`git log <branch>`, `git branch`) and changes
nothing. With `-S` it also changes the checked-out branch (`git switch`), and it always
switches back at the end.

## Requirements (as given by the user)

1. **N is asked before starting.** It is asked interactively, or passed with `-n N`.
2. **Subject format is mandatory.** Every commit must start with `BSP-` and have the form
   `BSP-<id> CVE-<yyyy>-<nnnnn> <any text>`
   (regex: `^BSP-[0-9]+ CVE-[0-9]{4}-[0-9]+ +[^ ]`; more than one space after the CVE id is accepted).
3. **Report, don't fix.** Tell the user if a commit is missing in some repo/branch, or if a
   commit message differs from the others. Nothing is edited.
4. **Fixed list of repo/branch pairs** (6 pairs: 3 in `lke`, 2 in `imx6linux`, 1 in
   `stm32_linux`). The list and its order are kept in `file_listing_repos_and_branches_for_Kernel.md`,
   next to this file.
   The script reads them from that file's table at startup (into `DEFAULT_TARGETS`), the same
   file read by `cve_cherry_pick.sh` and `cve_cherry_pick_xxx.sh`, so there is one list to edit.
   (It used to hold its own copy of the list, to be kept in sync by hand.)
   `CVE_LIST_MD` overrides the file path (for testing). If the table gives no pairs, the
   default run stops with exit 2; `-H` and explicit `REPO[:BRANCH]` arguments don't need it.
   Repo paths are relative to the script's folder (`~/WS_1TB/CVE`).
5. **Branch reading.** By default each branch is read with `git log <branch>`, without
   switching. With `-S` the script switches each repo to the requested branch itself
   (`git switch`) before reading it. (Originally switching was the default; the user later
   asked to make `git log <branch>` the default and switching opt-in with `-S`.)
6. **Fix vs. mark in the table.** In the side-by-side table, a `*` is put at the start of
   the `BSP-x CVE-y` cell when the subject text after the CVE id does not start with
   `mark affected code` (case-insensitive), so real fixes stand out from
   "mark affected code" commits. Starting with it, not equal to it: mark commits may carry a
   note, e.g. `mark affected code (in net/ceph/auth.c)`.

## Design choices

- **Matching across branches:** commits are matched by the **CVE id** in the subject, not
  by position or hash (hashes differ between trees). If the same CVE appears twice in one
  branch (e.g. "mark affected code" and the later fix), the occurrences are matched in order
  (`CVE-x`, `CVE-x (#2)`). A commit without a CVE id is keyed by a hash of its subject.
- **What is compared:** the **full message** (subject + body), not just the subject. When it
  differs, a `diff -u` against the first branch that has the commit is printed.
- **Report sections:**
  1. Table of the last N commits side by side (`BSP-x CVE-y` per cell, `*` on differing rows,
     `!!` on bad-format subjects). A `*` at the start of the cell (`*BSP-x CVE-y`) marks a fix,
     i.e. a subject whose text does not start with `mark affected code`; "mark affected code"
     commits get a space instead, so the columns stay aligned. Since the `*` is part of the
     cell, a CVE that is fixed in one branch but only marked in another makes the row differ.
     Cells are 26 characters wide.
  2. Subject format violations.
  3. Missing commits. For each, it says where the commit is: further back in the same branch
     (searched up to `-d DEPTH`, default 300), only on another local branch, or nowhere.
  4. Message differences.
  5. Order of the commits common to all branches.
- **Exit codes:** `0` all consistent, `1` differences found, `2` usage or repository error.
- **Colors** only when stdout is a terminal.

## Safety rules (only relevant with `-S`)

- **Before switching anything**, every repo is checked; the script stops (exit 2) without
  switching if any repo has:
  - uncommitted changes to tracked files (`git diff --quiet HEAD`), or
  - an operation in progress: `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `sequencer`,
    `rebase-merge`, `rebase-apply`.
- **Always switch back:** the original branch (or detached commit) of each repo is recorded
  first and restored in an `EXIT` trap, so it also happens on errors and Ctrl-C.
- Only **local** branches are accepted as targets.
- Without `-S` (the default) the branches are read with `git log <branch>` **without
  switching**. It gives the same result, and works while a repo is busy (e.g. in the middle
  of a cherry-pick).

## Options

```
check_cve_commits.sh [-n N] [-d DEPTH] [-S] [-H] [REPO[:BRANCH]...]
  -n N       number of commits to check (asked if omitted)
  -d DEPTH   how far back to look for missing commits (default 300)
  -S         git switch to each branch before reading it (default: git log <branch>, no switch)
  -H         check only the checked-out branch of lke, imx6linux, stm32_linux
  -h         help
REPO without :BRANCH uses its checked-out branch.
```

## Usage examples

```sh
./check_cve_commits.sh                    # asks for N, checks the 6 default pairs, no switching
./check_cve_commits.sh -n 10              # same, N given
./check_cve_commits.sh -S -n 10           # same check, with git switch to each branch
./check_cve_commits.sh -n 5 lke:ti-rt-linux-5.10.y stm32_linux:v5.10-stm32mp
./check_cve_commits.sh -H -n 10           # whatever is checked out in the 3 trees
```

## Lessons learned while writing it

- **Check the branch, not just the repo.** The first manual checks used whatever was checked
  out (HEAD), which had drifted from the branches listed in `CLAUDE.md`
  (e.g. `lf-5.10.y-unstable` instead of `lf-5.10.y`). The results were valid only for those
  branches. The header of the report now always shows which branch was read, at which commit.
- **`git rev-parse --git-path X` returns a path relative to the repo** (e.g.
  `.git/CHERRY_PICK_HEAD`). Testing it with `[ -e ... ]` from another folder silently fails;
  test it from inside the repo. This bug let a switch start while imx6linux was in the middle
  of a cherry-pick (git refused the switch, and the trap restored lke).
- **Multi-commit cherry-picks leave `sequencer/`**, which also blocks `git switch`, so it is
  part of the pre-check.
- **`git log --all` includes the local remotes** (`virtIMX`, `virtIMX2`), so commits from other
  trees show up. Use `--branches` to search only the repo's own local branches.
- **A subject without a blank line before the body** makes git treat the whole first
  paragraph as the subject (seen in BSP-23176 on imx6linux), so the one-line subject differs
  too, not just the body.

## Results at the time of writing (2026-12-01, N=10)

All six branches had the same 10 CVE commits in the same order, all in the correct format.
The only difference: **BSP-23176 / CVE-2026-43493** on both imx6linux branches has extra
text ("imx patch requires also: crypto: pcrypt - Delay write to padata->info …") that the
lke and stm32 branches don't have.

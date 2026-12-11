# cve_cherry_pick_xxx.sh — design notes

Notes for (re)producing `cve_cherry_pick_xxx.sh`, a variant of `cve_cherry_pick.sh`
(see `cve_cherry_pick.md`) for source commits whose subject starts with `xxx-` instead of `BSP-`.

## Purpose

Some CVE commits are first made with a placeholder subject
`xxx-<id> CVE-<yyyy>-<nnnnn> …` (exactly three lowercase `x`). This script propagates such a
commit to the other repo/branch pairs and, at the same time, turns it into the standard form
`BSP-<id> CVE-<yyyy>-<nnnnn> …`: every cherry-picked copy and the source commit itself are
amended, so all trees end up with the same `BSP-` message.

## Requirements (as given by the user)

Same as `cve_cherry_pick.sh`, with these differences:

1. **Source commit subject** must start with exactly `xxx-<digits>` (the first 3 characters are
   exactly `x`), e.g. `xxx-21589 CVE-2026-31637 …`, not `BSP-`.
2. **After each cherry-pick into a target, and on the source**, a `git commit --amend` replaces
   `xxx` with `BSP`, to comply with the standard message `BSP-XXXXX CVE-YYYY-ZZZZZ …`.
3. **Always prompt before each operation**, showing the one-line of the commit message.

## Flow

1. Read the repo/branch pairs from the table in `cve-check-repos-branches.md`.
2. **Source:** ask for the repo (default: current) and branch (default: current; `git branch` listed).
3. **Commit:** show the last 5 commits, ask for the commit ID (default: last). Stop if it doesn't
   exist, if the subject doesn't match `^xxx-([0-9]+) (CVE-[0-9]{4}-[0-9]+)`, or if it is a merge.
   The new subject is the same with the leading `xxx-` replaced by `BSP-`.
4. **Target menu:** known pairs minus the source pair, `a` = all, `o` = any other repo/branch.
5. **Plan:** print the commit, the new subject, the targets and the final source amend.
   No global confirmation: every step is confirmed on its own.
6. **For each target:**
   1. duplicate check (no changes needed) → "commit already found in target repo!",
   2. refuse if the repo is busy (see Safety),
   3. find the remote pointing to the source repo (if a different repo); offer to add one,
   4. **prompt** with the steps (`git switch …, git fetch …, git cherry-pick …`) and the source
      one-line → switch, fetch, cherry-pick,
   5. **prompt** with the new commit's one-line and `-> BSP-…` → `git commit --amend`,
   6. `git log --oneline -1`.
7. **Source commit:** **prompt** with its one-line and `-> BSP-…` → (switch to the source branch
   if needed) `git commit --amend`, then `git log --oneline -1`. See the limits below.
8. **Summary:** per target `picked`, `picked (not amended)`, `already`, `skipped` or `error`,
   plus the source status (`amended`, `not amended (declined)`,
   `not amended (not the last commit of the branch)`, `error`).

## Design choices

- **Duplicate check** on the target *branch*: a subject starting with `BSP-<id> <CVE>` **or**
  `xxx-<id> <CVE>` (same ids, followed by a space or end of line) counts as already there, so a
  copy that was picked earlier but not yet amended is not picked twice.
- **Amend keeps the message byte for byte** apart from the leading `xxx-`: the raw message is
  taken from `git cat-file commit HEAD`, only the first line's `xxx-` is changed, and it is
  committed with `git commit --amend --cleanup=verbatim -F <file>`. Without `verbatim`, git would
  drop lines starting with `#` (e.g. `#error …`) and change whitespace, and the messages would
  then differ between trees in `check_cve_commits.sh`.
- **Cherry-pick, then amend** (as the user described) rather than amending the source first.
  Declining an amend leaves that copy with the `xxx-` subject, reported as `picked (not amended)`.
- **No `cherry-pick -x`**, and git's cherry-pick output is shown only on failure (same as
  `cve_cherry_pick.sh`).
- **With `a` (all targets):** "already found", "skipped" and most errors continue with the next
  target; a failed cherry-pick stops the loop (that repo is left in the cherry-pick state).
  The source amend is still offered at the end.
- **Exit status:** `0` only if every target was picked and the source was amended; `1` otherwise;
  `2` input error.

## Limits on amending the source commit

Amending the source rewrites an existing commit, so (in line with the CLAUDE.md rule of not
rewriting history unless explicitly asked):

- It is done **only if the commit is the last one of the source branch**. Otherwise it would need
  a rebase; the script does not do that, says so, and leaves the commit unchanged.
- If the **source** commit is already on an `origin/*` branch
  (`git branch -r --contains <sha> --list 'origin/*'`), the script warns that amending rewrites a
  pushed commit (the branch would then need a force push) and amends only if `yes` is typed in full.
- The **target** commits are not checked against `origin`: each is created by the cherry-pick just
  before its amend and exists only locally, so amending it rewrites nothing shared.

## Safety rules

- Every change (cherry-pick, each amend, adding a remote) is confirmed with `(y/N)`, default No.
- A repo is not touched if it has uncommitted changes to tracked files, or a `MERGE_HEAD`,
  `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `sequencer`, `rebase-merge`, `rebase-apply` in progress
  (`git rev-parse --git-path` is tested from inside the repo).
- It never pushes, resets or rebases.
- Target repos are left on the target branch; the source repo on the source branch.

## Usage

```sh
cd ~/WS/CVE/lke && ../cve_cherry_pick_xxx.sh   # source defaults to lke and its current branch
~/WS/CVE/cve_cherry_pick_xxx.sh -h             # help
```

Example of a target step (illustrative):

```
==> imx6linux:lf-5.10.y
Steps: git switch lf-5.10.y, git fetch virtLKE, git cherry-pick <sha>
    <sha> xxx-21589 CVE-2026-31637 rxrpc: reject undecryptable rxkad response tickets
Cherry-pick this commit into imx6linux:lf-5.10.y? (y/N) [N]: y
git fetch virtLKE
git cherry-pick <sha>
    <new sha> xxx-21589 CVE-2026-31637 rxrpc: reject undecryptable rxkad response tickets
    -> BSP-21589 CVE-2026-31637 rxrpc: reject undecryptable rxkad response tickets
Amend it in imx6linux:lf-5.10.y (xxx- -> BSP-)? (y/N) [N]: y
git commit --amend
<amended sha> BSP-21589 CVE-2026-31637 rxrpc: reject undecryptable rxkad response tickets
```

For testing, `CVE_WS` (workspace folder) and `CVE_LIST_MD` (table file) can point to throwaway
repos instead of the real trees.

## Related files

- `cve_cherry_pick.sh` / `cve_cherry_pick.md` — the same for commits already starting with `BSP-`.
- `cve-check-repos-branches.md` — the known repo/branch pairs (read by this script).
- `check_cve_commits.sh` / `check_cve_commits.md` — check that the CVE commits match afterwards.

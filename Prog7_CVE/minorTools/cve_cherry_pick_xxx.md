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
4. **One prompt per target** for both the cherry-pick and the amend (the user found two
   prompts per target redundant). The source amend at the end keeps its own prompt.
5. **Switch back at the end.** Every repo the script switched (targets and source) goes back
   to the branch it was on when the script started.
6. **Only the listed pairs.** Cherry-pick and `commit --amend` are offered only for the
   repo/branch pairs in `file_listing_repos_and_branches_for_Kernel.md`: the targets are chosen only from that
   list, and the source commit is amended only if the source repo/branch is in it too.
7. **Only the listed repos as source.** The source repo must be one of those in the same file;
   any local branch of it is accepted.

## Flow

1. Read the repo/branch pairs from the table in `file_listing_repos_and_branches_for_Kernel.md`.
2. **Source:** show the listed repos and ask for one (default: current, if listed); stop if it is not
   a listed repo. Then ask for the branch (default: current; `git branch` listed).
3. **Commit:** show the last 5 commits, ask for the commit ID (default: last). Stop if it doesn't
   exist, if the subject doesn't match `^xxx-([0-9]+) (CVE-[0-9]{4}-[0-9]+)`, or if it is a merge.
   The new subject is the same with the leading `xxx-` replaced by `BSP-`.
4. **Target menu:** the pairs listed in `file_listing_repos_and_branches_for_Kernel.md` minus the source pair,
   and `a` = all of them. There is no option for any other repo/branch (the earlier
   `o) other repo/branch` was removed). If no pair is left, it stops.
5. **Plan:** print the commit, the new subject, the targets and the final source amend.
   No global confirmation: every step is confirmed on its own.
6. **For each target:**
   1. duplicate check (no changes needed) → "commit already found in target repo!",
   2. refuse if the repo is busy (see Safety),
   3. find the remote pointing to the source repo (if a different repo); offer to add one,
   4. **one prompt** with the steps (`git switch …, git fetch …, git cherry-pick …,
      git commit --amend (xxx- -> BSP-)`), the source one-line and `-> BSP-…`
      → switch, fetch, cherry-pick, `git commit --amend`,
   5. `git log --oneline -1`.
7. **Source commit:** if the source repo/branch is listed in `file_listing_repos_and_branches_for_Kernel.md`,
   **prompt** with its one-line and `-> BSP-…` → (switch to the source branch if needed)
   `git commit --amend`, then `git log --oneline -1`. See the limits below. If it is not
   listed, it is not amended and no prompt is shown.
8. **Switch back:** every repo switched in steps 6–7 is switched back to its initial branch
   (see Safety).
9. **Summary:** per target `picked`, `already`, `skipped`, `error`, or
   `error (picked, amend failed)`,
   plus the source status (`amended`, `not amended (declined)`,
   `not amended (not listed in file_listing_repos_and_branches_for_Kernel.md)`,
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
  Both run after a single confirmation; declining it skips the target entirely, so a target
  never ends up with an `xxx-` copy by choice. If the amend itself fails, the copy keeps the
  `xxx-` subject and is reported as `error (picked, amend failed)`.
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

- It is done **only if the source repo/branch is listed** in `file_listing_repos_and_branches_for_Kernel.md`
  (the source may be an unlisted branch of a listed repo: it is then only read for the cherry-pick).
- It is done **only if the commit is the last one of the source branch**. Otherwise it would need
  a rebase; the script does not do that, says so, and leaves the commit unchanged.
- If the **source** commit is already on an `origin/*` branch
  (`git branch -r --contains <sha> --list 'origin/*'`), the script warns that amending rewrites a
  pushed commit (the branch would then need a force push) and amends only if `yes` is typed in full.
- The **target** commits are not checked against `origin`: each is created by the cherry-pick just
  before its amend and exists only locally, so amending it rewrites nothing shared.

## Safety rules

- Every change is confirmed with `(y/N)`, default No: one prompt per target (cherry-pick +
  amend), one for adding a remote, one for the source amend.
- A repo is not touched if it has uncommitted changes to tracked files, or a `MERGE_HEAD`,
  `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `sequencer`, `rebase-merge`, `rebase-apply` in progress
  (`git rev-parse --git-path` is tested from inside the repo).
- It never pushes, resets or rebases.
- **Switch back to the initial branches.** The first time `switch_to` switches a repo, it
  records the branch the repo was on (or the commit, if detached). At the end, before the
  summary, every recorded repo is switched back; this also runs from an `EXIT` trap, so it
  happens on errors and Ctrl-C too (only once). A repo that is busy at that point (typically a
  failed cherry-pick left to resolve) is **not** switched back: it stays on the target branch
  with a warning, because the conflict has to be resolved there. Repos the script never
  switched are not touched.

## Usage

```sh
cd ~/WS_1TB/CVE/lke && ../cve_cherry_pick_xxx.sh   # source defaults to lke and its current branch
~/WS_1TB/CVE/cve_cherry_pick_xxx.sh -h             # help
```

Example of a target step (illustrative):

```
==> imx6linux:lf-5.10.y
Steps: git switch lf-5.10.y, git fetch virtLKE, git cherry-pick <sha>, git commit --amend (xxx- -> BSP-)
    <sha> xxx-21589 CVE-2026-31637 rxrpc: reject undecryptable rxkad response tickets
    -> BSP-21589 CVE-2026-31637 rxrpc: reject undecryptable rxkad response tickets
Cherry-pick and amend this commit into imx6linux:lf-5.10.y? (y/N) [N]: y
git fetch virtLKE
git cherry-pick <sha>
git commit --amend
<amended sha> BSP-21589 CVE-2026-31637 rxrpc: reject undecryptable rxkad response tickets
```

For testing, `CVE_WS` (workspace folder) and `CVE_LIST_MD` (table file) can point to throwaway
repos instead of the real trees.

## Related files

- `cve_cherry_pick.sh` / `cve_cherry_pick.md` — the same for commits already starting with `BSP-`.
- `file_listing_repos_and_branches_for_Kernel.md` — the repo/branch pairs (read by this script); the only
  targets offered, the only repos accepted as source, and the only sources whose commit is amended.
- `check_cve_commits.sh` / `check_cve_commits.md` — check that the CVE commits match afterwards.

# commitChangesList.sh — design notes

Notes for (re)producing `commitChangesList.sh`, the script that lists, for every kernel
repo/branch pair, the range of local commits not yet pushed to `origin`.

## Purpose

After CVE commits have been added (and cherry-picked across trees), record for each
repo/branch which commits are about to be pushed: from the last commit already on `origin`
to the local `HEAD`. The result is a text file, one line per pair.

## Requirements (as given by the user)

1. Work from `~/WS_1TB/CVE` (the script `cd`s to its own folder, which is that one).
2. Go into each repo and branch listed in `file_listing_repos_and_branches_for_Kernel.md`, in order.
3. For each of them:
   - `git pull --rebase`
   - `pushed_commit` = last commit pushed to origin
   - `local_commit` = the last commit (`HEAD`)
   - check that `local_commit` is ahead of `pushed_commit`

   (The user first called them `current_commit` and `future_commit`, then chose these names.)
4. Save to a file one line per pair, in the form

   ```
   <repo>    <branch>           = from <pushed_commit> to <local_commit>
   ```

   e.g.

   ```
   LKE     ti-rt-linux-5.10.y = from c9f59ac99b28c8cda133c55393d1dbfd3197c948 to 85513c7097d22e26d28d3e616ebe562992337297
   ```
5. The output file starts with a header line naming the columns: `repo`, `branch`,
   `pushed_commit`, `local_commit`, marked as a comment (starting with `# `).

## Design choices

- **Pair list:** read from the table of `file_listing_repos_and_branches_for_Kernel.md` with the same
  `sed` pattern used by `check_cve_commits.sh`, `cve_cherry_pick.sh` and
  `cve_cherry_pick_xxx.sh`. `CVE_LIST_MD` overrides the file (for testing).
- **Switching:** `git pull --rebase` works only on the checked-out branch, so the script
  `git switch`es to each branch. At the end (also on error or Ctrl-C, via `trap … EXIT`)
  every repo is switched back to the branch (or detached commit) it was on.
- **Safety check first:** before switching anything, every repo must have no uncommitted
  changes to tracked files and no merge/rebase/cherry-pick in progress; otherwise it exits
  with 2 and nothing is touched (same check as `check_cve_commits.sh -S`).
- **Pull:** plain `git pull --rebase` (uses the branch's configured upstream). If it fails
  and a rebase was left in progress (conflict), the script runs `git rebase --abort`, so the
  branch is back to how it was before the pull; the pair gets an `ERROR` line and the script
  goes on with the next pair.
- **pushed_commit:** `<branch>@{upstream}` after the pull, i.e. `origin/<branch>` as just
  fetched. **local_commit:** `HEAD`. Both as full 40-character hashes.
- **Ahead check:** `git rev-list --count` in both directions. If it is not strictly ahead
  (0 commits ahead, or any behind) the line is still written, with
  `# WARNING: not ahead of origin (ahead A, behind B)` appended.
- **Output format:** repo name exactly as in `file_listing_repos_and_branches_for_Kernel.md` (e.g. `lke`;
  the user's example wrote `LKE`, but the user then asked for the names unchanged, not upper case),
  columns padded to the longest repo and branch names. Lines are also printed on stdout; progress, git output
  and warnings go to stderr.
  The first line is the header, marked as a comment, with the same column widths as the data rows;
  `pushed_commit` is padded to 40 characters (a full hash) so the names sit above their columns.
  The four names and the comment mark are set in one place at the top of the script
  (`HDR_REPO`, `HDR_BRANCH`, `HDR_PUSHED`, `HDR_LOCAL`, `HDR_COMMENT='# '`). The comment mark
  counts as part of the first column (its width is at least that of `# repo`), so the columns
  stay aligned.

  ```
  # repo  branch             = from pushed_commit                            to local_commit
  lke     ti-rt-linux-5.10.y = from 248d48257d0c273a896a89d2d6f434b511dfbca7 to 78824cb45fa08ffadfd7fc94ff9fdbf182e0d281
  ```
- **Output file:** `commitChangesList.txt` next to the script, overwritten each run;
  `-o FILE` to change it.
- **Never** pushes, commits or resets. The only history change is the one `git pull --rebase`
  itself makes to the local unpushed commits when origin has moved.

## Exit status

0 every pair ahead of origin; 1 at least one pair not ahead or failed; 2 usage/setup error
(list file missing, not a repo, dirty repo).

## Testing

Tested on throwaway repos (bare "origin" + clones) with: a branch ahead by 2, a branch with
nothing to push (warning), a branch whose origin moved (clean rebase), and a branch whose
rebase conflicts (aborted, `ERROR` line, branch left as before). The original branch was
restored in every repo.

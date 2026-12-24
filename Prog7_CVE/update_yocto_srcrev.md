# update_yocto_srcrev.sh — design notes

Notes for (re)building `update_yocto_srcrev.sh`, also in another project: what it must do,
what it reads, how it works, and what to change when the paths or names differ.

## Purpose

After the kernel CVE commits have been pushed, the Yocto BSP layer must point to them.
Each kernel recipe (`.bb`) pins a kernel repo/branch to a commit with `SRCREV`. The script moves
every pinned commit from the last pushed one (`pushed_commit`) to the new one (`local_commit`),
on every Yocto branch, asking before each change and each commit.

Typical sequence:

1. `./commitChangesList.sh` → writes `commitChangesList.txt` (one line per kernel repo/branch).
2. `./pushAllKernels.sh` → pushes the kernel branches.
3. `./update_yocto_srcrev.sh -n` (dry run: see what would change), then `./update_yocto_srcrev.sh`.
4. `./pushAllRecipes.sh` → checks and pushes the Yocto branches.

`./releaseKernelsAndRecipes.sh` does the whole sequence in one go (see `releaseKernelsAndRecipes.md`).

## Requirements (as given by the user)

1. Use the information in `file_listing_branches_and_recipes_for_YoctoBSP.md` and
   `commitChangesList.txt` (its first line, starting with `#`, is a comment).
2. Work in the folder of the kernel recipes, `~/WS_1TB/CVE/yocto-meta-exorint/recipes-kernel/linux`.
3. `git switch` to every branch in the "Branch" column of the list file; on each, check that the
   recipe files of the "Recipe" column exist.
4. In each recipe find the values (the strings between `""`) of:
   - `SRCNAME`: exactly once per file; the kernel repo (1st column of `commitChangesList.txt`);
   - one or more pairs, on two consecutive lines, of `SRCBRANCH` (the kernel branch, 2nd column)
     and `SRCREV` (the commit). Every pair is handled the same way.
5. Find the line of `commitChangesList.txt` with repo = `SRCNAME` and branch = `SRCBRANCH`:
   - if `SRCREV` ≠ `pushed_commit` (the value after `from`): tell the user and offer to exit for
     further checks;
   - if `SRCREV` = `pushed_commit`: replace it with `local_commit` (the value after `to`),
     after the user confirms "from … to …".
6. Write this md file, so the script can be rebuilt if moved to another project.
7. After each `git switch` to a Yocto branch, run `git pull --rebase` (added later).
8. If after the pull a `SRCREV` differs from `pushed_commit`, check whether `pushed_commit` is in
   earlier commits and say when it changed; if it never appears there may be a mistake: say that
   it is not found and exit (added later).
9. If `pushed_commit` is found in an earlier commit (so the pull, or another commit, changed the
   value), it must be possible to replace `SRCREV` with `local_commit` anyway; if it is not found,
   exit without changing it (added later).

## Inputs

**List file** (`file_listing_branches_and_recipes_for_YoctoBSP.md`): a Markdown table, one row per
branch/recipe, parsed by the pattern `` | <n> | `<branch>` | `<recipe>` | ``:

```
| 1 | `exorint-3.x.x`     | `linux-ti_5.10.bb` |
```

**Commit list** (`commitChangesList.txt`, written by `commitChangesList.sh`): lines starting with `#`
and blank lines are skipped; every other line must match

```
<repo> <branch> = from <40-hex pushed_commit> to <40-hex local_commit> [anything]
```

(the trailing text can be a `# WARNING …` note). Other lines (e.g. `= ERROR: …`) are reported and
ignored, so a recipe that needs them gets "no line for repo … branch …".

**Recipes**: lines of the form (an override suffix such as `:us01-ca16` is optional, and must be
the same on both lines of a pair):

```
SRCNAME = "lke"
SRCBRANCH = "ti-rt-linux-5.10.y"
SRCREV = "9ccb92c46aee4b4a714e089f5e8ccb97721f9005"

SRCBRANCH:us01-ca16 = "ti-rt-linux-5.10.y_pgd_ca"
SRCREV:us01-ca16 = "c9f59ac99b28c8cda133c55393d1dbfd3197c948"
```

Matched at the start of the line: `^SRCNAME\s*=\s*"…"`, `^SRCBRANCH(:x)?\s*=\s*"…"`, and on the
**next** line `^SRCREV(:x)?\s*=\s*"<hex>"`.

## Algorithm

1. Read both input files. Group the list rows by branch (order of first appearance).
   Build `FROM[repo|branch]` and `TO[repo|branch]` from the commit list.
2. `cd` to `<repo>/recipes-kernel/linux`. Unless `-n`, check that the Yocto repo has no
   uncommitted changes to tracked files, no merge/rebase/cherry-pick in progress, and no editor
   swap file (`.*.sw?`) in the recipe folder (a recipe open in vim would get out of step when the
   branch changes). Any of these → exit 2, nothing touched.
3. Remember the current branch; on exit, switch back to it — but only if the working tree is
   clean (otherwise stay, so uncommitted edits are not carried to another branch).
4. For each branch: `git switch`, then `git pull --rebase`. If the pull fails and a rebase was
   left in progress (conflict), run `git rebase --abort` so the branch is as before the pull; then
   it is a problem (below), and "no" skips the whole branch. Then, for each recipe of that branch:
   - missing file → problem;
   - `SRCNAME` not exactly once → problem;
   - for each `SRCBRANCH` line: next line not the matching `SRCREV` → problem; otherwise look up
     `SRCNAME|SRCBRANCH`:
     - no line → problem;
     - `SRCREV` = `local_commit` → "already at local_commit" (so a second run is harmless);
     - `SRCREV` ≠ `pushed_commit` → search the history of the recipe on the branch:
       `git log -1 -S'"<pushed>"' <branch> -- <recipe>` gives the newest commit that added or
       removed the quoted `pushed_commit`:
       - no such commit → `pushed_commit … NOT FOUND`, "there may be a mistake", **exit 1** at once
         (no prompt, also in dry run): the commit list is probably wrong or out of date;
       - the commit removed it → report that commit (short hash, committer date `%Y-%m-%d %H:%M`,
         author, subject) with the `SRCREV<sfx>` value before (`<commit>^`) and after it; add
         "came in with this git pull --rebase" if it is not an ancestor of the `HEAD` saved before
         the pull, and the current value if later commits changed it again;
       - the commit added it (still in the file, but not as that `SRCREV`) → report it;
       in both "found" cases ask `[r]eplace SRCREV<sfx> <current> with local_commit <local>, [s]kip it,
       or [e]xit?` (repeated until one of the three; end of input = exit):
       - `r` → replace the current value with `local_commit` on that line only
         (`sed -i "<n>s/\"<current>\"/\"<local>\"/"`); it is committed with the branch's other edits;
       - `s` → leave this value as it is (counted as skipped) and go on with the next pairs,
         recipes and branches; the branch still gets the commit/revert/stop question;
       - `e` → exit 3 at once: nothing after it is processed (not even the next branches' switch
         and pull); edits already made on the current branch stay uncommitted there.
       In a dry run the commit is reported and the choice is only announced.
     - else ask "Change SRCREV<sfx> from <pushed> to <local>?"; yes → replace the value **on that
       line only** (`sed -i "<n>s/\"<pushed>\"/\"<local>\"/"`).
   - no pair at all in the file → problem.
   A "problem" is printed and the user is asked "Exit now for further checks?"
   (yes → exit 1; no → skip it and go on).
5. After the recipes of a branch, if anything changed: show `git diff --stat` and ask
   `[c]ommit`, `[r]evert and go on`, or `[s]top here`. This choice is needed because the next
   `git switch` must start from a clean tree. The default message follows the existing commits:
   `Kernel TI / IMX / STM32 CVE update`, listing only the recipes changed
   (`linux-ti*` → TI, `linux-imx*` → IMX, `linux-stm*` → STM32, in that order); `-m` overrides it.
6. Exit 0 if everything was done, 1 if anything was skipped, declined, reverted or stopped, or a
   `pushed_commit` was not found, 2 for usage/setup errors, 3 if the user chose `[e]xit` at the
   "replace, skip or exit" question (so a deliberate stop can be told apart).
   On an exit in the middle, edits not yet committed on the current branch are left there
   (and the repo stays on that branch); branches committed before keep their commits.

Never pushes. The only commits are the ones confirmed at step 5.

## Options

- `-n` dry run: reads each local branch with `git show <branch>:<path>` (no switch, no pull, no
  edits, no prompts) and prints what would change, so it may show older values than a real run; the safety checks of step 2 are skipped.
- `-c FILE` another commit list. `-m MESSAGE` commit message.
- Environment for tests: `YOCTO_LIST_MD`, `YOCTO_REPO`, `COMMIT_LIST`.
- Answers are read from stdin, so tests can pipe them in (`printf 'y\nn\nc\n' | …`).

## Moving it to another project

Change, at the top of the script:

- `LIST_MD`, `REPO`, `COMMIT_LIST`: where the list file, the Yocto repo and the commit list are
  (now: next to the script).
- `RECIPE_DIR`: the recipe folder inside the Yocto repo (now `recipes-kernel/linux`).
- `label()` and the `TI IMX STM32` order: how recipe names map to the default commit message.

If the variable names differ (e.g. `KBRANCH` instead of `SRCBRANCH`), change the three regexes of
the algorithm. If the commit list has another format, change the regex that fills `FROM`/`TO`.

## Testing

- Dry run on the real repo: all 12 SRCREV values of the 4 branches found, each matching its
  `pushed_commit`; the repo was not touched.
- On a throwaway clone of the repo (with a commit list where one `pushed_commit` was altered):
  swap file → exit 2; changes accepted and declined one by one; commit, revert and the
  mismatch prompt (skip) all as expected; commit messages built from the edited recipes;
  original branch restored. A second dry run reported the updated values as "already at local_commit".
- `git pull --rebase`, on a throwaway clone with its own bare origin: a branch with a new commit on
  origin was fast-forwarded and the SRCREV commit went on top; branches already up to date went on;
  a branch with a local commit conflicting with origin had its rebase aborted (left on its local
  commit) and was skipped; original branch restored, working tree clean.
- SRCREV changed after the pull: on the same kind of clone, a "colleague" pushed a SRCREV change on
  `exorint-scarthgap`; the script reported the commit (hash, date, author, subject, old → new) and
  that it came with the pull; then each answer was tried on a fresh clone:
  `r` → `SRCREV` set to `local_commit` and committed with the other edits, exit 0;
  `s` → value kept, the other SRCREV of the file still updated and committed, exit 1;
  `e` → run stopped at once, earlier edit on that branch left uncommitted, later branches untouched, exit 3.
  A dry run gave the same report, without the "came with the pull" line.
- `pushed_commit` never in history (commit list with a made-up `pushed_commit`): `NOT FOUND`,
  exit 1 without prompt, both in a dry run on the real repo (untouched) and in a real run on a
  clone (original branch restored, working tree clean).

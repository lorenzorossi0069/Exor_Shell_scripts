# pushAllRecipes.sh — design notes

Notes for (re)producing `pushAllRecipes.sh`, the script that pushes every branch of the Yocto layer
`yocto-meta-exorint` listed in `file_listing_branches_and_recipes_for_YoctoBSP.md`.

## Purpose

After the recipes' `SRCREV` values have been updated and committed, push all the Yocto branches in one
go, safely. It is the last step of the sequence:

1. `./commitChangesList.sh` — writes `commitChangesList.txt`.
2. `./pushAllKernels.sh` — pushes the kernel branches.
3. `./update_yocto_srcrev.sh` — moves the recipes' `SRCREV` to the pushed commits and commits them.
4. `./pushAllRecipes.sh` — pushes the Yocto branches.

Push the kernels first: a recipe must not point to a kernel commit that is not on origin.
The script does **not** check this.

## Requirements (as given by the user)

1. Move to the folder of the Yocto BSP recipes (currently `~/WS_1TB/CVE/yocto-meta-exorint/recipes-kernel/linux`).
2. `git switch` to every branch specified in `file_listing_branches_and_recipes_for_YoctoBSP.md`.
3. For each of them:
   - `git pull --rebase`;
   - check with `git status` that a push can be done safely;
   - `git push`.
4. Name it `pushAllRecipes.sh`, write this md file and update `CLAUDE.md`.

## Design choices

- **Branch list:** read from the table with the same `sed` pattern as `update_yocto_srcrev.sh`
  (`` | <n> | `<branch>` | `<recipe>` | ``). A branch with several recipes is handled once:
  git pushes branches, not single files.
- **Readiness check first:** if anything fails, exit 2 and nothing is switched, pulled or pushed:
  - no staged or modified tracked files (`git status --porcelain --untracked-files=no`);
  - no operation in progress (`MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `sequencer`,
    `rebase-merge`, `rebase-apply`, `BISECT_LOG`);
  - no editor swap file (`.*.sw?`) in the recipe folder, as in `update_yocto_srcrev.sh`;
  - each listed branch exists locally and tracks `origin/<branch>`.
- **Pull:** if `git pull --rebase` leaves a rebase in progress (conflict), `git rebase --abort` puts
  the branch back as before; it is not pushed, and the script goes on with the next branch.
- **Safe to push**, checked after the pull: `git status` clean, no operation in progress, not behind
  origin, every listed recipe present. Otherwise the branch is not pushed and the reason is shown.
- **What is pushed:** the log and `diff --stat` of `origin/<branch>..HEAD` are shown. All local commits
  of the branch are pushed, also those that touch other files. Nothing ahead → no push.
- **Confirmations** (not asked by the user; same as `pushAllKernels.sh`): each push is asked, and after
  each push it asks whether to go on with the next branch (no, the default = stop, exit 3).
  `-y` asks nothing. Answers are read from stdin.
- **Push:** `git push origin <branch>`, never `--force`.
- **Dry run `-n`:** only the readiness check and the commits ahead/behind as last fetched.
- **Restore:** at the end (also on error or Ctrl-C) the repo is switched back to its original branch
  or detached commit.

## Exit status

0 every branch pushed or with nothing to push; 1 some branch not pushed (switch/pull/push failed,
not safe, or declined); 2 usage/setup error or repo not ready (nothing was done); 3 stopped by the
user at the "go on" question after a push.

## Testing

Real pushes only on a throwaway repo with its own bare "origin", with 5 branches: 1 commit ahead (and
2 recipes listed); 1 ahead with origin moved (clean rebase); nothing to push; a conflict with origin;
a listed recipe missing.

- Staged file, or editor swap file → "not ready", exit 2.
- `-n` → commits ahead/behind, origin unchanged.
- Push = y, go on = n → first branch pushed, the others `NOT DONE`, exit 3.
- `-y` → the first two pushed, "nothing to push" for the third, conflicting rebase aborted, missing
  recipe not pushed; exit 1.
- No answers (stdin empty) → nothing pushed.
- In every real run the original branch was restored.

On the real `yocto-meta-exorint` only `-n` was run.

## Moving it to another project

Change `LIST_MD` (branch/recipe table), `REPO` and `RECIPE_DIR` at the top of the script.
`YOCTO_LIST_MD` and `YOCTO_REPO` override the first two (for testing).

# releaseKernelsAndRecipes.sh — design notes

Notes for (re)producing `releaseKernelsAndRecipes.sh`, the script that pushes the kernel branches,
points the Yocto recipes to the new commits and pushes the recipes.

## Purpose

One script for the sequence that was done with four:

| Step | What                                                             | Before                  |
|------|------------------------------------------------------------------|-------------------------|
| 1    | record `pushed_commit` → `local_commit` of every kernel pair     | `commitChangesList.sh`  |
| 2    | push the kernel branches                                         | `pushAllKernels.sh`     |
| 3    | move `SRCREV` from `pushed_commit` to `local_commit`, and commit | `update_yocto_srcrev.sh`|
| 4    | push the Yocto branches                                          | `pushAllRecipes.sh`     |

The four scripts still work on their own and share the same `commitChangesList.txt`.
Run `./check_cve_commits.sh` before it, to check that the CVE commits match across the branches.

## Requirements (as given by the user)

1. A single script which merges and optimizes all the operations of the four scripts.
2. In this order:
   1. list the new commit hashes of each kernel repo's branch, needed to update the recipes;
   2. push the kernels, which makes `local_commit` = `pushed_commit` on each kernel branch;
   3. update the recipes' `SRCREV` with the new values, after the kernels have been pushed;
   4. push to origin the new recipes, pointing to the new kernels.

## Inputs and output

- `file_listing_repos_and_branches_for_Kernel.md`: the kernel repo/branch pairs.
- `file_listing_branches_and_recipes_for_YoctoBSP.md`: the Yocto branches and their recipes.
- Recipes: `SRCNAME` exactly once, and `SRCBRANCH[:x]` immediately followed by `SRCREV[:x]`
  (format in `update_yocto_srcrev.md`).
- `commitChangesList.txt`: written at step 1 in the format of `commitChangesList.sh`; the previous
  one is read first (see "Running it again"). A pair with nothing to push has a trailing `# …` note.

## Options

- `-n` dry run: uses the local branches and origin as last fetched; no fetch, switch, commit or
  push, and no file written.
- `-y` does not ask the routine questions (push, commit). Unusual cases are still asked: a failed or
  not pushed pair, an unexpected `SRCREV`, problems in the recipes.
- `-o FILE` commit list to write. `-m MESSAGE` commit message of the recipes (default
  `Kernel TI / IMX / STM32 CVE update`, with only the recipes changed).
- Environment, for tests: `CVE_LIST_MD`, `YOCTO_LIST_MD`, `YOCTO_REPO`, `COMMIT_LIST`.
- Answers are read from stdin; end of input = quit.

## Design choices

- **Readiness check first, for all repos** (kernels and Yocto): no staged or modified tracked files,
  no operation in progress, every listed branch exists and tracks `origin/<branch>`, no editor swap
  file in the recipe folder. Otherwise exit 2 and nothing is done.
- **One fetch per repo**, instead of a pull per branch and per script. The kernels are fetched at
  step 1, the Yocto repo at step 3.
- **Switch only if needed:** a branch is switched to and rebased (`git pull --rebase`) only if origin
  has commits it does not have. Pushes use explicit refs, so they need no checkout. Switching a
  kernel tree is slow and touches many files. A Yocto branch is also switched to when its recipes
  are edited; they are read with `git show`.
- **Conflicts:** a conflicting rebase is aborted and the branch left out. For a kernel pair the user
  is asked whether to go on without it, before `commitChangesList.txt` is overwritten.
- **Push:** never forced. If origin moved after the fetch the push is refused and reported.
  One question per push: `[p]ush, [s]kip, [q]uit`.
- **SRCREV only to commits on origin:** a pair whose kernel push failed or was skipped is not used in
  the recipes. At step 4 a Yocto branch is not pushed if a listed recipe is missing or pins a commit
  that is not on `origin/<SRCBRANCH>` of its kernel repo. This also blocks a wrong pin that was
  already there.
- **Edits of a Yocto branch** are collected first, then confirmed together (`[c]ommit all, choose
  [o]ne by one, [s]kip, [q]uit`), written and committed. Quitting leaves no uncommitted edits. If
  the commit fails, the edits are reverted and the branch is not pushed.
- **Unexpected SRCREV** (neither `pushed_commit` nor `local_commit`):
  - it is an older commit of the same kernel branch, or `pushed_commit` appears in the recipe's
    history → the reason is shown and the user chooses `[r]eplace, [s]kip, [q]uit`;
  - neither → probable mistake: exit 1, nothing changed on that Yocto branch. The kernels are
    already pushed, and Yocto branches handled before it keep their local commits.

  `update_yocto_srcrev.sh` checks only the recipe's history. The first case was added for kernels
  pushed without updating the recipes.
- **Restore:** at the end (also on error or Ctrl-C) every repo is switched back to its original
  branch or detached commit, unless it has uncommitted changes.

## Running it again

After a stop or an error, run it again. If a pair has nothing to push and its `local_commit` is the
one in the previous `commitChangesList.txt`, the `pushed_commit` of that file is kept: it is the
value the recipes still have. If new kernel commits were added in between, the old `SRCREV` is
handled as "unexpected" (older commit of the same branch) and `r` replaces it.

## Exit status

0 all done; 1 something failed or was skipped; 2 usage/setup error or a repo not ready (nothing was
done); 3 stopped by the user.

## Testing

On the real repos only `-n` was run: 6 kernel pairs and 12 `SRCREV` values found, all matching
their `pushed_commit`.

Real runs only on throwaway repos with their own bare "origin" (2 kernel repos with 3 branches,
2 Yocto branches), 24 scenarios:

- all with `-y`, then a second run with nothing to do; all with prompts; one by one; dry run;
- stopped after each step and run again, also with a new kernel commit in between;
- no answers (stdin empty): nothing pushed;
- origin moved (kernel, Yocto); rebase conflict (kernel: go on or stop; Yocto);
- fetch failed; push refused by origin; commit refused by a hook;
- kernel push skipped; a recipe that already pins an unpushed commit: not pushed;
- unexpected `SRCREV`: explained by the history, or not (exit 1);
- staged file, swap file: exit 2; starting from a detached HEAD: restored.

## Moving it to another project

Change the paths at the top of the script (`KERNEL_MD`, `YOCTO_MD`, `YREPO`, `COMMIT_LIST`,
`RECIPE_DIR`), and in `message()` how recipe names map to the commit message. If the recipes use
other variable names, change the regexes in `read_recipe()`.

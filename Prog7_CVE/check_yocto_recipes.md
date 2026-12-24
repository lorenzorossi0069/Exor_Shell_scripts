# check_yocto_recipes.sh — design notes

Notes for (re)producing `check_yocto_recipes.sh`, the script that checks that the kernel
recipes listed in `file_listing_branches_and_recipes_for_YoctoBSP.md` are present on each
branch of the Yocto layer repo `yocto-meta-exorint`.

## Purpose

`file_listing_branches_and_recipes_for_YoctoBSP.md` is the fixed list of which `.bb` recipes
under `recipes-kernel/linux/` must be found on each branch (`exorint-3.x.x`,
`exorint-scarthgap`, `exorint-scarthgap-ab`, `exorint-scarthgap-unstable`).
The script checks every branch against that list and reports what is missing.

## Requirements (as given by the user)

1. A fixed file listing, per branch, the recipes that must be found in
   `~/WS_1TB/CVE/yocto-meta-exorint/recipes-kernel/linux` (the table in
   `file_listing_branches_and_recipes_for_YoctoBSP.md`, same layout as
   `file_listing_repos_and_branches_for_Kernel.md`).
2. A script that checks these recipes on each branch.

## Design choices

- **List:** read from the table with the same `sed` pattern used for the kernel list
  (`` | <n> | `<branch>` | `<recipe>` | ``). Rows of the same branch are grouped; branches are
  checked in the order they first appear. `YOCTO_LIST_MD` and `YOCTO_REPO` override the list
  file and the repo (for testing).
- **Read-only, no switching:** a recipe is found if `git cat-file -e <branch>:recipes-kernel/linux/<recipe>`
  succeeds, so the checked-out branch and working tree are never touched, and uncommitted
  changes in `yocto-meta-exorint` do not matter. It does not fetch.
- **Local or origin:** local branches by default; `-r` checks `origin/<branch>` as last fetched.
- **Report:** per branch its short hash, then `ok` / `MISSING` per recipe; a branch that does
  not exist is reported as `MISSING branch`. With `-a`, the other `.bb` files in the folder that
  are not in the table are listed as `other` (information only, not an error).
  Colours only when stdout is a terminal.
- Only presence is checked, not the recipe contents.

## Exit status

0 all recipes found; 1 some recipe or branch missing; 2 usage/setup error
(list file missing or empty, repo not found).

## Testing

Run on the real repo (local and `-r`): all 9 recipes found, working tree and branch unchanged.
With a test list (`YOCTO_LIST_MD`) holding a recipe absent from its branch and a non-existent
branch: both reported as `MISSING`, exit 1.

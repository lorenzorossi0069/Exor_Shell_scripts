# CVE automation

How to apply CVE fixes to the Exor Linux 5.10.y kernels, and the scripts that help doing it.

- **Part 1** – [workflow](#1-workflow-in-short), [workspace](#2-workspace) and [scripts](#3-scripts)
- **Part 2** – the steps in detail: [patch or whitelist](#4-find-out-if-the-code-is-used), [patch](#5-apply-the-patch), [whitelist](#6-whitelist-mark-affected-code), [commit](#7-commit), [cherry-pick](#8-copy-the-commit-to-the-other-branches), [release](#9-release-kernels-and-recipes), [Jira](#10-jira)
- **Part 3** – reference: [building](#11-build-a-kernel), [list of used files](#12-rebuild-the-list-of-used-files), [prompts used to create the scripts](#appendix-prompts-used-to-create-the-scripts)

Most scripts have a design note with the same name (`<script>.md`): requirements, choices, tests, and how
to recreate the script. `CLAUDE.md` is the summary read by Claude.

`<workspace>` below is the folder that holds this file and the kernel trees.

---

# Part 1 – Overview

## 1. Workflow in short

| # | Step | Tool |
|---|------|------|
| 1 | Choose a ticket and get the upstream patch | `workInProgress_CVEs.sh`, `first_new_cve_links.py` |
| 2 | Check if the affected file is used by our kernels | object lists, `configGreps.sh` |
| 3 | Used: patch it. Not used: whitelist it. On **one** branch | by hand (or with AI) |
| 4 | Commit as `BSP-<id> CVE-<id> <title>` | by hand |
| 5 | Copy the commit to all the other kernel branches | `cve_cherry_pick.sh` |
| 6 | Check that all branches have the same CVE commits | `check_cve_commits.sh` |
| 7 | Push the kernels, update `SRCREV` in `yocto-meta-exorint`, push the recipes | `releaseKernelsAndRecipes.sh` |
| 8 | Update and close the ticket on Jira | by hand |

> **Always:** one commit = one CVE = one ticket, and `git pull --rebase` before starting to work on a
> branch and again before pushing. It gets the commits of the others and puts your unpushed commits on top.

## 2. Workspace

Each subfolder is its own git repository.

| Folder | Platform | Base kernel | Architectures | Branches handled by the scripts |
|--------|----------|-------------|---------------|---------------------------------|
| `imx6linux/` | NXP i.MX | 5.10.72 | ARM and ARM64 | `lf-5.10.y`, `lf-5.10.y-unstable` |
| `lke/` | TI | 5.10.145 | ARM | `ti-rt-linux-5.10.y`, `ti-rt-linux-5.10.y-unstable`, `ti-rt-linux-5.10.y_pgd_ca` |
| `stm32_linux/` | ST STM32MP | 5.10.240 | ARM | `v5.10-stm32mp` |
| `yocto-meta-exorint/` | Yocto layer | – | – | `exorint-3.x.x`, `exorint-scarthgap`, `exorint-scarthgap-ab`, `exorint-scarthgap-unstable` |
| `kernel_org_linux/` | upstream linux-stable, for reference only | – | – | `linux-5.10.y`, `linux-6.1.y`, `master` |

The lists used by the scripts are in two files; change them there only:

- `file_listing_repos_and_branches_for_Kernel.md`: kernel repos and branches
- `file_listing_branches_and_recipes_for_YoctoBSP.md`: Yocto branches and their kernel recipes

`v5.10-stm32mp-unstable` exists on origin but is not in the list, so no script handles it.

The three kernels have different sublevels: `stm32_linux` is the most recent, so it may already contain a
fix that the other two need.

## 3. Scripts

Run them from `<workspace>`. Unless noted, `-h` shows the help.

**Daily work**

| Script | What it does |
|--------|--------------|
| `workInProgress_CVEs.sh [-o file]` | Saves your *Highest* CVE tickets (*Analysis*, then *Closed*) to `workInProgress_CVEs.txt` |
| `first_new_cve_links.py '<jira URL>'` | Shows the links of the first *Highest* / *New* ticket of a Jira search page |
| `cve_cherry_pick.sh` | Copies a CVE commit to other kernel branches (interactive) |
| `cve_cherry_pick_xxx.sh` | The same for a commit named `xxx-<id> CVE-…`: also renames it to `BSP-<id> CVE-…` |
| `check_cve_commits.sh [-n N]` | Checks that the last N commits match on all kernel branches |
| `releaseKernelsAndRecipes.sh [-n] [-y]` | Pushes kernels, updates and pushes the recipes. `-n` = dry run |

**Single steps of the release** (already included in `releaseKernelsAndRecipes.sh`)

| Script | What it does |
|--------|--------------|
| `commitChangesList.sh` | Writes `commitChangesList.txt`: pushed and local commit of each kernel branch |
| `pushAllKernels.sh [-n] [-y]` | Pushes the kernel branches |
| `update_yocto_srcrev.sh [-n]` | Updates `SRCREV` in the recipes, and commits |
| `pushAllRecipes.sh [-n] [-y]` | Pushes the Yocto branches |
| `check_yocto_recipes.sh [-r] [-a]` | Checks that the listed recipes exist on each Yocto branch |

**Finding out which code is used**

| Script | What it does |
|--------|--------------|
| `nightRebuildToFindObjects.sh` | Builds every defconfig of every tree (very long). No `-h`: it starts at once |
| `nightRebuildToFindObjects_FAST.sh <logfile>` | Builds one defconfig per platform. No `-h` |
| `findObjects.sh` | Writes the lists of built objects, `objects_in_<repo>_<date>.txt`. No `-h` |
| `filter_defconfigs.sh [-n] <logfile>` | From the log of the rebuild, lists the defconfigs built without errors |
| `configGreps.sh <text>` | Searches a text (e.g. `CONFIG_…`) in the kernel configs. No `-h`. It does not search `imx6linux/arch/arm64/configs` |
| `kernel_org_linux/findAllPatchesOf.sh <function> <file>` | Saves the history of a function to `<function>.log` |

---

# Part 2 – The steps in detail

## 4. Find out if the code is used

The patch shows the affected files, e.g. `diff --git a/net/netfilter/nfnetlink_osf.c b/net/netfilter/nfnetlink_osf.c`.
To list them all:

```sh
grep '^+++ b/' <CVE>.patch | sed 's|+++ b/||'
```

Search each `.c` file in the object lists, **with its path** and with `.o` instead of `.c`
(the name alone can match a different file):

```sh
grep 'net/netfilter/nfnetlink_osf\.o' objects_in_*.txt
```

| Result, for each kernel tree | What to do |
|--------|------------|
| Found | The file is used: [apply the patch](#5-apply-the-patch) |
| Not found | The file is not used: [whitelist it](#6-whitelist-mark-affected-code) |
| The file already starts with `#error CVE-…` | Already whitelisted: add a line for the new CVE |
| The file is not in that tree, or does not have the vulnerable code | Nothing to patch or whitelist |

The answer can differ between trees: for CVE-2026-52999 the file was whitelisted in `lke` and `imx6linux`, and
patched in `stm32_linux`.

A header (`.h`) or a `Makefile` never appears in the lists: check which `.c` files use it.

## 5. Apply the patch

From the root of the kernel tree, on an up-to-date branch, first check, then apply only if there are no errors:

```sh
git apply --check <CVE>.patch     # or: patch -p1 --dry-run < <CVE>.patch
git apply <CVE>.patch             # or: patch -p1 < <CVE>.patch
```

**If it does not apply**, it may need earlier patches. Look at the history of the function in the upstream tree:

```sh
cd kernel_org_linux
git switch linux-5.10.y && git pull
./findAllPatchesOf.sh ip6_parse_tlv net/ipv6/exthdrs.c     # writes ip6_parse_tlv.log
```

It works for functions in source files, not for example for a `Makefile`. The log starts from the first line of the file
that matches the name: check that it is the function and not a prototype or a call.

**If there is no patch for 5.10.y**, it may not have been backported (yet): look for it in the nearest newer
stable branch (`linux-5.15.y`, then `linux-6.1.y`, …) and adapt it.

AI is promising for both problems: it often finds the names of the prerequisite patches and the links to the
sources, or ports the patch to our kernel. Always review the result and build it.

**After patching**, check at least that the file compiles, with a defconfig that uses it
(see [Build a kernel](#11-build-a-kernel)):

```sh
make <defconfig>
make net/netfilter/nfnetlink_osf.o
```

## 6. Whitelist (mark affected code)

A file that no kernel of ours builds does not need the patch now, but must be marked. Add at the **beginning** of the
`.c` file one line for each CVE:

```c
#error CVE-2024-56615
#error CVE-2024-26885
```

If a future defconfig includes this file, the build stops and shows which CVEs must be fixed.

**Check:** build the kernel and the modules with a defconfig of the platform. No error means that the file is not used
by *that* defconfig; the object lists cover the others.

```sh
make us04_defconfig && make Image -j8 && make modules -j8     # example for i.MX ARM64
```

If the file already had an `#error CVE-…` line, this check is not needed.

## 7. Commit

The format is mandatory: Jira uses it to link the commit to the ticket.

```
BSP-<ticket> CVE-<year>-<number> <title of the patch> [optional text or link]
```

```sh
git commit -m "BSP-1234 CVE-2024-56615 correction of possible stack overflow"
git commit -m "BSP-23878 CVE-2026-52999 mark affected code"      # whitelist
```

`xxx-` instead of `BSP-` is used for commits on a development branch (e.g. `ti-rt-linux-5.10.y_DEV_LorenzoRossi`), so that
Jira does not link them yet.

> **Before the release, no `xxx-` commit must be left on the branches to push** (`cve_cherry_pick_xxx.sh` renames them to `BSP-`).
> `releaseKernelsAndRecipes.sh` does **not** check this. `check_cve_commits.sh` reports the subjects in the wrong format.

## 8. Copy the commit to the other branches

```sh
./cve_cherry_pick.sh          # or ./cve_cherry_pick_xxx.sh for an xxx- commit
./check_cve_commits.sh -n 5   # the last 5 commits must match on all branches
```

`cve_cherry_pick.sh` asks for the source branch, the commit and the targets (one or all). A branch that already has a commit for
the same ticket and CVE is not changed. If a cherry-pick has conflicts, solve them by hand in that tree.

**By hand.** The kernels are similar, so a commit can also be copied between repos. Add the other repo as a remote, and
its branches can be used like those of the current one:

```sh
cd imx6linux
git remote -v                          # is it already there?
git remote add virtLKE ../lke/         # only the first time
git fetch virtLKE
git cherry-pick <commit>
```

`imx6linux` and `stm32_linux` already have `virtLKE`.

## 9. Release kernels and recipes

```sh
./releaseKernelsAndRecipes.sh -n      # dry run: shows what would be done
./releaseKernelsAndRecipes.sh         # asks before each push and commit
```

1. writes the pushed and local commit of each kernel branch to `commitChangesList.txt`;
2. pushes the kernel branches;
3. updates `SRCREV` in the recipes of each Yocto branch, and commits;
4. pushes the Yocto branches.

If it is stopped, run it again: it goes on from there. The dry run does not fetch, so it does not show what others have
pushed since your last fetch.

## 10. Jira

**Find the tickets.** Open <https://exorint.atlassian.net/issues?filter=15287>, whose filter is for example:

```
project = "BSP" and type = CVE and status NOT IN (Closed)
and "CVE Package Name[Short text]" ~ linux
and "CVE EPSS Rating (Scaled)[Number]" >= 5000 and "CVE Rating[Number]" >= 4
ORDER BY cf[11209] DESC, priority DESC, due ASC, created DESC
```

Sort by priority, highest first, and start from the first ticket. It links to a page such as
<https://nvd.nist.gov/vuln/detail/cve-2026-52999>, with the description of the problem and the links to the patches.
The links are usually the same fix for different kernel versions: **prefer the one for 5.10.y**, otherwise the nearest newer one.

The scripts read the login from `~/.config/jira_credentials` (see `workInProgress_CVEs.md`).

**Close the ticket** (still by hand; AI could help here too). Example:
<https://exorint.atlassian.net/browse/BSP-23878>. Fields to edit:

1. **Fix Build/s**
   - whitelisted: `N/A` (not `NA`: the slash is needed for the reports);
   - patched: the number of the build that contains the fix, from `yocto-meta-exorint`.
     **TODO: say in which file, or how, the number is found.**
2. **TODO: other fields to edit, and the final status.**

---

# Part 3 – Reference

## 11. Build a kernel

Set the environment in the same shell used for `make`. `CFLAGS` and `LDFLAGS` must be emptied, or the build fails.

| | ARM64 (`imx6linux` only) | ARM (all three trees) |
|---|---|---|
| Configs | `arch/arm64/configs/` | `arch/arm/configs/` |
| Image | `Image` | `zImage` |

```sh
# ARM64
source /opt/exorintos-2.x.x/2.x.x/environment-setup-aarch64-poky-linux;CFLAGS="";LDFLAGS=""
# ARM
source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
```

Then, from the root of the kernel tree:

```sh
ls arch/arm64/configs/ | grep _defconfig     # available configs (arch/arm/configs/ for ARM)
make us04_defconfig                          # writes .config
make Image -j8                               # zImage for ARM
make modules -j8
```

The Exor ARM64 configs are `us04_defconfig`, `us04_fastboot_defconfig`, `us04_ma22_defconfig`,
`us04_secure_defconfig`, `us04_xsafety_wtsn_defconfig`, `us04_xsafety_wtsn_secure_defconfig` and `us06_ci24_defconfig`.

## 12. Rebuild the list of used files

A source file is used if at least one defconfig builds its object. So all the defconfigs are built one after the other,
**without `make clean` or `make mrproper` in between**, and then the objects are listed. There are four cases:
i.MX ARM64, i.MX ARM, TI ARM and STM32 ARM.

```sh
./nightRebuildToFindObjects.sh                # asks if it must clean first: y
./findObjects.sh                              # writes objects_in_<repo>_<date>.txt
./filter_defconfigs.sh nightRebuildToFindObjects.sh_<date>.log
```

- Answer `y` to the cleanup, otherwise objects of older builds stay in the lists. It runs `make mrproper`, which also deletes
  `.config`.
- The rebuild switches the trees to `lf-5.10.y`, `ti-rt-linux-5.10.y` and `v5.10-stm32mp` and leaves them there. Commit your
  work first.
- It has the workspace path written inside: change it if the workspace is moved.
- Errors in the log are normal for configs we do not use, e.g. `imx_v8_defconfig` stops on `#error` lines. An error in a config
  that we **do** use must be checked: a CVE was whitelisted by mistake, or the build is broken and its objects are missing from the list.

---

# Appendix: prompts used to create the scripts

Kept as a record, with only the spelling corrected. The scripts have changed since: the `.md` file of each script is the
up-to-date description.

### 1. `check_cve_commits.sh`

```text
use a given list of repos and branches, which for now is described hereafter
~/WS/CVE/lke, branch ti-rt-linux-5.10.y_pgd_ca
~/WS/CVE/lke, branch ti-rt-linux-5.10.y-unstable
~/WS/CVE/lke, branch ti-rt-linux-5.10.y
~/WS/CVE/imx6linux, branch lf-5.10.y
~/WS/CVE/imx6linux, branch lf-5.10.y-unstable
~/WS/CVE/stm32_linux, branch v5.10-stm32mp

using git log I want to check that all of them have the same last N commit messages, where N is a number asked before starting.
Each commit must mandatorily start with BSP- and have a form like BSP-xxxx CVE-YYYY-xxxxx followed by any text.
During this test there is no need to edit anything, and inform user if in some of them a commit is not found or commit message is different from others.

as aside work, also write a shell script to do this
Name it check_cve_commits.sh
```

### 2. `cve_cherry_pick_xxx.sh` – cherry-pick and rename `xxx-` to `BSP-`

```text
ok, now prepare another script, similar to the cve_cherry_pick but with these differences:
the commit of source repo must not start with BSP-XXXX but exactly with 3 x char, eg instead of BSP-XXXXX it will be xxx-XXXXX, where the first 3 char are exactly "x"
and when doing cherry-pick to target repo and source, a git commit --amend will be done to replace xxx with BSP, in order to comply with standard commit message BSP-XXXXX CVE-YYYY-ZZZZZ ...
always prompt before doing operation, showing the oneline of commit message
```

### 3. `cve_cherry_pick.sh` – cherry-pick from one branch to all the others

```text
prepare a script to cherry-pick a given commit (or the last one if not specified) from the currently selected repo and branch to all other repos and branch of the known list of repos and branches of *.md memory file, following these instructions:
prompt for source repo and branch. If not specified take the current.
prompt for commit ID to cherry pick. If not specified take the last one.
prompt for target repo and branch. List options with git branch.
move to target repo and do a git switch to selected target branch.
If target repo is different from source repo, do a git fetch remote virtLKE.
check if a commit with the same message already exists in target repo, by searching for string that begin with BSP-XXXXX CVE-YYYY-ZZZZZ, and if it is found, exit saying "commit already found in target repo!",
else do a git cherry-pick of source commit ID.
At end show git log of last commit, to show it has been added.
```

### 4. `commitChangesList.sh` – list the new kernel commits for the next BSP

```text
prepare a script which moves to folder (currently it is) ~/WS/CVE/
then move into each subfolder and branch specified in file_listing_repos_and_branches_for_Kernel.md
for each of them do:
 git pull --rebase
 find the last commit pushed to origin and save it as pushed_commit
 find the last commit (HEAD) and save it as local_commit
 check that the local_commit is ahead of pushed_commit
repeat this for all items of file_listing_repos_and_branches_for_Kernel.md
save into a file the following infos

<repo>    <branch>           = from <pushed_commit> to <local_commit>
example
LKE     ti-rt-linux-5.10.y = from c9f59ac99b28c8cda133c55393d1dbfd3197c948 to 85513c7097d22e26d28d3e616ebe562992337297
name this script as commitChangesList.sh, write also a commitChangesList.md and let claude project know about it
suggest me if there are more suitable names for indicated variables and filename
```

### 5. `file_listing_branches_and_recipes_for_YoctoBSP.md` – list of the recipes

```text
prepare a file named file_listing_branches_and_recipes_for_YoctoBSP.md used to have a fixed file containing items.
This file will tell which yocto bb recipes file should be found under each branch in (currently) path ~/WS/CVE/yocto-meta-exorint/recipes-kernel/linux

for git switch exorint-3.x.x following files should be found:
linux-imx-rt_5.10.bb
linux-stm_5.10.bb
linux-ti_5.10.bb

for git switch exorint-scarthgap following files should be found:
linux-imx-rt_5.10.bb
linux-ti_5.10.bb

for git switch exorint-scarthgap-ab following files should be found:
linux-imx-rt_5.10.bb
linux-ti_5.10.bb

for git switch exorint-scarthgap-unstable following files should be found:
linux-imx-rt_5.10.bb
linux-ti_5.10.bb
```

### 6. `update_yocto_srcrev.sh` – put the new kernel commits into the recipes

```text
prepare a script which uses informations found in following files:
1) file_listing_branches_and_recipes_for_YoctoBSP.md
2) commitChangesList.txt (its first line starting with # is a comment)

Move to folder of yocto recipes for BSP (currently found in) ~/WS/CVE/yocto-meta-exorint/recipes-kernel/linux
do a git switch to any yocto branch listed in file file_listing_branches_and_recipes_for_YoctoBSP.md (column named "Branch") and then a git pull --rebase
for each switch:
 verify that there are the yocto recipe files listed in same file (column named "Recipe")
 edit each of these files as follows:
  find values (strings among "") of following variables
    SRCNAME: it appears only once in each file, and it is the name of the kernel repo (currently first column of commitChangesList.txt)
    Then there may be one or more couples of variables (in two consecutive lines)
    SRCBRANCH: it is the name of the kernel branch of selected kernel repo (currently second column of commitChangesList.txt)
    SRCREV: it is the last known pushed_commit (before git pull --rebase) that is the value after from in file commitChangesList.txt (currently third column of commitChangesList.txt)
 for example:
    SRCNAME = "imx6linux"
    SRCBRANCH = "lf-5.10.y"
    SRCREV = "9d83f3cf7e0dc719f51451f94eeee7b03973c4a0"
 there is always only one SRCNAME for each file, but in some files there may be two sets SRCBRANCH and two SRCREV values,
 so in these cases repeat operations for each set

 use lines of file commitChangesList.txt and identify its line containing:
  repo = value of SRCNAME
  branch = value of SRCBRANCH
  and check if read value of SRCREV is the same as pushed_commit in file commitChangesList.txt (that is the value after "from")
  if they differ, check if SRCREV appears in a previous commit, inform user that SRCREV has changed,
  and ask if user wants to continue, replacing the found SRCREV with local_commit of commitChangesList.txt (that is the value after "to").
  At the end, in the bb recipe file SRCREV value will be replaced with local_commit

  before writing prompt user to confirm change from ... to ...

For example we have an yocto recipe file:

DESCRIPTION = "Linux TI Kernel"
SECTION = "kernel"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://COPYING;md5=6bc538ed5bd9a7fc9398086aedcd7e46"

SRCNAME = "lke"
SRCBRANCH = "ti-rt-linux-5.10.y"
SRCREV = "9ccb92c46aee4b4a714e089f5e8ccb97721f9005"

SRCBRANCH:us01-ca16 = "ti-rt-linux-5.10.y_pgd_ca"
SRCREV:us01-ca16 = "c9f59ac99b28c8cda133c55393d1dbfd3197c948"

[...]

and in commitChangesList.txt we have lines:
# repo       branch                      = from pushed_commit                            to local_commit
lke          ti-rt-linux-5.10.y_pgd_ca   = from c9f59ac99b28c8cda133c55393d1dbfd3197c948 to 85513c7097d22e26d28d3e616ebe562992337297
lke          ti-rt-linux-5.10.y-unstable = from afa565267dd5e782bdae206a29e3f6462256e2ab to 1e1cec8a80a5a148bc0bfe118706d105b2cc1027
lke          ti-rt-linux-5.10.y          = from 9ccb92c46aee4b4a714e089f5e8ccb97721f9005 to 027dc08c200d37c6f52480a2fdd46aa1a457bb50
imx6linux    lf-5.10.y                   = from 9d83f3cf7e0dc719f51451f94eeee7b03973c4a0 to ee32a0a02358f4a47ce3b6f52e7312c24e5e053e
imx6linux    lf-5.10.y-unstable          = from e420a862b68e3bf67d07ff2e27850ae9349c7814 to e57fa3d511fbfd3b3cd149d968de177b3b114be9
stm32_linux  v5.10-stm32mp               = from ed3bf13f3c60e5b2e26a98040217ef2b9e2f3c1b to 7eed0ac11e4490f88f74f45ed0d6c261b558ac8c

then replace
SRCREV = "9ccb92c46aee4b4a714e089f5e8ccb97721f9005"
with
SRCREV = "027dc08c200d37c6f52480a2fdd46aa1a457bb50"

and replace second set (which is found in this example):
SRCREV:us01-ca16 = "c9f59ac99b28c8cda133c55393d1dbfd3197c948"
with
SRCREV:us01-ca16 = "85513c7097d22e26d28d3e616ebe562992337297"

at end write also an md file to describe how to rebuild script if moved on another project
```

Claude also added the automatic commit of the recipes. Rename the `xxx-` commits to `BSP-` before running it
(see [Commit](#7-commit)).

### 7. `pushAllKernels.sh`

```text
Prepare a script which switches to all repo and branches of file_listing_repos_and_branches_for_Kernel.md
and for each of them do:
check with git status that they are ready to be pushed (all stages have been committed, there are no pending operations like cherry pick)
git switch to repo and branch
git pull --rebase
git push
after each push, before git switch, prompt user

call this script pushAllKernels.sh
prepare also an md file to reproduce script
```

### 8. `pushAllRecipes.sh`

```text
prepare a script which moves to folder of yocto recipes for BSP (currently found in) ~/WS/CVE/yocto-meta-exorint/recipes-kernel/linux
does a git switch to all recipes of relative branch specified in file_listing_branches_and_recipes_for_YoctoBSP.md
and, for each of them does:
git pull --rebase
check with git status if a push can be done safely
do git push
Name it pushAllRecipes.sh, prepare md file and update claude.md
```

### 9. `releaseKernelsAndRecipes.sh` – all the release steps in one script

```text
do a single script which merges and optimizes all operations of following scripts:
 commitChangesList.sh
 pushAllKernels.sh
 update_yocto_srcrev.sh
 pushAllRecipes.sh
This new script's responsibility comes from previous scripts in this order:
1) commitChangesList.sh provides a list of new commit hashes for each kernel repo's branch to have informations to update yocto recipes
2) pushAllKernels.sh is done after previous step, making local_commit = pushed_commit for each kernel branch
3) update_yocto_srcrev.sh updates yocto recipes' SRCREV value with the new after kernel has been pushed
4) pushAllRecipes.sh pushes to origin the new recipes, pointing to new kernels
```

### 10. `night_and_after.sh` – not created yet

```text
prepare a script refactoring the operations of following files:
execute
- nightRebuildToFindObjects.sh with hardwired answer y (cleanup before rebuild)
modify it in order that output file has no the .sh extension coming from $0.
Then execute instructions from
filter_defconfigs.sh using the above output file
Then execute
- findObjects.sh
```

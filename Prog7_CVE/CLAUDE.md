# CLAUDE.md

This workspace is for backporting and applying CVE fixes to Exor Linux kernel trees.
It is **not** a git repository. Each subfolder is its own independent git repo.

## Layout

| Folder                | Target SoC   | Branch               | Base kernel | Architectures       |
|-----------------------|--------------|----------------------|-------------|---------------------|
| `imx6linux/`          | NXP i.MX     | `lf-5.10.y`          | 5.10.72     | `arm` (32-bit) **and** `arm64` |
| `lke/`                | TI           | `ti-rt-linux-5.10.y` | 5.10.145    | `arm` (32-bit) only |
| `stm32_linux/`        | ST STM32MP   | `v5.10-stm32mp`      | 5.10.240    | `arm` (32-bit) only |

All three trees are 5.10-based but at different sublevels and with vendor changes, so an upstream
patch may apply cleanly to one tree and need manual adaptation in another. Always check context
before applying.

In future, whole BSPs (not just kernels) may be added here. Work happens in the three kernel trees; `yocto-meta-exorint` is only checked for its kernel recipes.

## Build environment

Always source the matching Yocto SDK environment in the **same shell** before running `make`
(the `CFLAGS=""` / `LDFLAGS=""` resets are required, because the SDK flags break kernel builds):

- **32-bit ARM** (`imx6linux`, `lke`, `stm32_linux`):
  ```sh
  source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
  ```
  Configs are in `arch/arm/configs/`. The image target is `zImage`.

- **ARM64** (`imx6linux` only):
  ```sh
  source /opt/exorintos-2.x.x/2.x.x/environment-setup-aarch64-poky-linux;CFLAGS="";LDFLAGS=""
  ```
  Configs are in `arch/arm64/configs/`. The image target is `Image`.

Typical build sequence (from the kernel root):
```sh
make <defconfig>
make zImage -j8      # or: make Image -j8 for arm64
make modules -j8
make dtbs
```
Because the Bash tool does not keep shell state between calls, combine `source ...` and `make` in one command.
To check that a patched file compiles, you can usually build only the object (e.g. `make net/netfilter/nfnetlink_osf.o`) after configuring.

`./filter_defconfigs.sh [-n] logfile` filters the stderr log of a full rebuild
(`nightRebuildToFindObjects.sh`): it keeps every `using <defconfig>` line whose build block has no
`error` (warnings are allowed), and every `build for` header line, with a blank line before each header.
`-n` prints only the defconfig names; `-l` (the old lenient mode, now the default) is accepted and ignored.
The result goes to `<logfile name>_FILTERED.<ext>` next to the input (design notes and requirements in `filter_defconfigs.md`).

## CVE workflow

1. Get the upstream fix, usually from linux-stable `linux-5.10.y`.
2. Apply it to each affected tree (`git am` / `git apply -3`, or cherry-pick across trees as described below).
3. Commit with the established message convention:
   ```
   BSP-<jira-id> CVE-<yyyy>-<nnnnn> <original upstream subject>
   ```
   Optionally put the upstream commit URL at the end of the subject or in the body.
4. **"mark affected code" commits.** When a tree contains the vulnerable code but it is not built in
   our configs, the convention is to add `#error CVE-<id>` as the first line of the affected source file.
   Commit it as `BSP-<jira-id> CVE-<id> mark affected code`. Any future config that enables that code will then fail to build,
   which flags the unpatched CVE. Several `#error` lines can stack in the same file.
   Before deciding to mark instead of fix, check the relevant `defconfig`s to see whether the code is enabled.

The same CVE/BSP ticket is often handled across all three trees with matching commit subjects.
Use `git log --oneline --grep CVE-<id>` in each repo to see where a CVE is already handled.
To check that the last N CVE commits match across all trees/branches, run `./check_cve_commits.sh`
(design notes and requirements in `check_cve_commits.md`).
To cherry-pick a CVE commit to the other repos/branches listed in `file_listing_repos_and_branches_for_Kernel.md`,
run `./cve_cherry_pick.sh` (interactive; `-h` for help). It skips a target branch that already has
a commit starting with the same `BSP-<id> CVE-<id>`, and copies the message unchanged (no `-x`)
(design notes and requirements in `cve_cherry_pick.md`).
For a source commit whose subject starts with the placeholder `xxx-<id> CVE-<id>` instead of `BSP-`,
use `./cve_cherry_pick_xxx.sh`: it confirms every step, amends each cherry-picked copy and the source
commit (only if it is the last of its branch) to `BSP-<id> CVE-<id> …`
(design notes and requirements in `cve_cherry_pick_xxx.md`).
Before pushing, `./commitChangesList.sh [-o file]` switches to each pair of
`file_listing_repos_and_branches_for_Kernel.md`, runs `git pull --rebase` (aborting a conflicting rebase),
and writes to `commitChangesList.txt` a comment header line (`# repo branch = from pushed_commit to local_commit`),
then one such line per pair, warning when HEAD is not ahead of origin; it restores the original branches at the end
(design notes and requirements in `commitChangesList.md`).
`./pushAllKernels.sh [-n] [-y]` checks that every repo of `file_listing_repos_and_branches_for_Kernel.md`
is ready (nothing staged or modified, no operation in progress), then per pair switches, runs
`git pull --rebase` (aborting a conflicting rebase) and, after showing the commits and asking, `git push`;
after each push it asks whether to go on (no = stop, exit 3). It warns when `HEAD` no longer matches
`local_commit` in `commitChangesList.txt` and restores the original branches
(design notes and requirements in `pushAllKernels.md`).

## Yocto BSP layer

`yocto-meta-exorint/` is the Exor Yocto layer. `file_listing_branches_and_recipes_for_YoctoBSP.md`
lists, per branch, the kernel recipes that must be in `recipes-kernel/linux/`.
`./check_yocto_recipes.sh [-r] [-a]` checks them on every branch without switching
(`-r` = `origin/<branch>`, `-a` = also list the other `.bb` files)
(design notes and requirements in `check_yocto_recipes.md`).
`./update_yocto_srcrev.sh [-n] [-c file] [-m msg]` on every branch of that list, after `git pull --rebase`
(aborting a conflicting rebase and skipping the branch), sets each recipe's `SRCREV` from `pushed_commit`
to `local_commit` as listed in `commitChangesList.txt`, confirming every change and asking per branch
to commit/revert/stop (design notes and requirements in `update_yocto_srcrev.md`).
`./pushAllRecipes.sh [-n] [-y]` then pushes every branch of that list: it checks that the repo is ready
(nothing staged or modified, no operation in progress), then per branch switches, runs `git pull --rebase`
(aborting a conflicting rebase), checks with `git status` that a push is safe and, after showing the commits
and asking, runs `git push`; after each push it asks whether to go on (no = stop, exit 3). It restores the
original branch. Run it after `pushAllKernels.sh`, so that no recipe points to an unpushed kernel commit
(design notes and requirements in `pushAllRecipes.md`).

## Release: kernels and recipes in one go

`./releaseKernelsAndRecipes.sh [-n] [-y] [-o file] [-m msg]` does the whole sequence of
`commitChangesList.sh`, `pushAllKernels.sh`, `update_yocto_srcrev.sh` and `pushAllRecipes.sh`:
it writes `commitChangesList.txt`, pushes the kernel branches, moves the recipes' `SRCREV` to the pushed
commits and commits them, then pushes the Yocto branches. It checks all repos first, fetches each once and
switches a kernel branch only if origin has moved. It never sets a `SRCREV` to a commit that is not on origin.
`-n` = dry run, `-y` = ask only about unusual cases. If stopped (exit 3), run it again to go on
(design notes and requirements in `releaseKernelsAndRecipes.md`).

## Jira scripts

Both read the Jira credentials from `JIRA_EMAIL`/`JIRA_API_TOKEN` or `~/.config/jira_credentials`
(never stored in the scripts or in this workspace).

- `./first_new_cve_links.py '<jira issues URL>'` prints the links in the description of the first
  `priority = Highest AND status = New` ticket of a Jira search page (e.g. filter 15287), in the page's
  sort order; `--priority` / `--status` change the conditions. It checks the login first, because Jira
  answers a search with bad credentials with no ticket instead of an error
  (design notes and requirements in `first_new_cve_links.md`).
- `./workInProgress_CVEs.sh [-o file]` saves the Highest CVE tickets assigned to the user, status
  Analysis then Closed, to `workInProgress_CVEs.txt`
  (design notes and requirements in `workInProgress_CVEs.md`).

## Cross-tree cherry-picking

To move commits between trees, add the other tree as a local remote so it acts like a branch of the same repo:

```sh
cd lke
git remote add virtIMX ../imx6linux/
git fetch virtIMX
git cherry-pick <sha>
```

Existing local remotes are `imx6linux` → `virtLKE` (`../lke/`) and `stm32_linux` → `virtLKE` (`../lke/`);
`lke` has no local remotes. Check `git remote -v` before adding new ones.
`cve_cherry_pick.sh` uses whichever remote points to the source repo, and offers to add one if none does. The `origin` remotes are on `git@bitbucket.org:exorint/<repo>.git`.

## Rules

- Never push to `origin`, rewrite history, or reset branches unless explicitly asked.
- Work in the tree the user names. Don't propagate a fix to the other trees unless asked.

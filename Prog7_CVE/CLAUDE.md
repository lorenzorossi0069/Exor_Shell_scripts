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

In future, whole BSPs (not just kernels) may be added here. For now, work happens only in the three kernel trees.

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
To cherry-pick a CVE commit to the other repos/branches listed in `cve-check-repos-branches.md`,
run `./cve_cherry_pick.sh` (interactive; `-h` for help). It skips a target branch that already has
a commit starting with the same `BSP-<id> CVE-<id>`, and copies the message unchanged (no `-x`)
(design notes and requirements in `cve_cherry_pick.md`).
For a source commit whose subject starts with the placeholder `xxx-<id> CVE-<id>` instead of `BSP-`,
use `./cve_cherry_pick_xxx.sh`: it confirms every step, amends each cherry-picked copy and the source
commit (only if it is the last of its branch) to `BSP-<id> CVE-<id> …`
(design notes and requirements in `cve_cherry_pick_xxx.md`).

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

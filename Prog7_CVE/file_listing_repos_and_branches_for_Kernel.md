# Repos and branches

The list of repo/branch pairs the workspace scripts work on, in this order
(repos are folders next to this file, in `~/WS_1TB/CVE`):

| # | Repo          | Branch                        |
|---|---------------|-------------------------------|
| 1 | `lke`         | `ti-rt-linux-5.10.y_pgd_ca`   |
| 2 | `lke`         | `ti-rt-linux-5.10.y-unstable` |
| 3 | `lke`         | `ti-rt-linux-5.10.y`          |
| 4 | `imx6linux`   | `lf-5.10.y`                   |
| 5 | `imx6linux`   | `lf-5.10.y-unstable`          |
| 6 | `stm32_linux` | `v5.10-stm32mp`               |

When checking that CVE commits are consistent, use these pairs, not only the branches in
the Layout table of `CLAUDE.md`. The checked-out branches drift
(e.g. `lf-5.10.y-unstable`, `ti-rt-linux-5.10.y_pgd_ca`), so checking HEAD is not enough.

The scripts read this table, so this is the only place to change the list.
Keep the row format (`` | <n> | `<repo>` | `<branch>` | ``): rows are parsed by that pattern.


# Yocto BSP branches and kernel recipes

The kernel recipes (`.bb` files) that must be found on each branch of the Yocto layer repo
`yocto-meta-exorint` (a folder next to this file, in `~/WS_1TB/CVE`), under
`recipes-kernel/linux/`, in this order:

| # | Branch                       | Recipe                  |
|---|------------------------------|-------------------------|
| 1 | `exorint-3.x.x`              | `linux-imx-rt_5.10.bb`  |
| 2 | `exorint-3.x.x`              | `linux-stm_5.10.bb`     |
| 3 | `exorint-3.x.x`              | `linux-ti_5.10.bb`      |
| 4 | `exorint-scarthgap`          | `linux-imx-rt_5.10.bb`  |
| 5 | `exorint-scarthgap`          | `linux-ti_5.10.bb`      |
| 6 | `exorint-scarthgap-ab`       | `linux-imx-rt_5.10.bb`  |
| 7 | `exorint-scarthgap-ab`       | `linux-ti_5.10.bb`      |
| 8 | `exorint-scarthgap-unstable` | `linux-imx-rt_5.10.bb`  |
| 9 | `exorint-scarthgap-unstable` | `linux-ti_5.10.bb`      |

Recipe paths are relative to `yocto-meta-exorint/recipes-kernel/linux/`.
The branches hold other recipes too (other kernel versions, `linux-imx-headers_*`, …):
only the ones listed here are tracked.

Scripts read this table, so this is the only place to change the list.
Keep the row format (`` | <n> | `<branch>` | `<recipe>` | ``): rows are parsed by that pattern.

#file to print USED defconfig, separated by build for [imx / ti / stm32]:

awk '
function flush(  i) { for (i = 1; i <= n; i++) if (i != u || ok) print blk[i]; n = 0; u = 0 }
/^using[ \t]/   { flush(); blk[++n] = $0; u = n; ok = 1; next }
/^build for/    { blk[++n] = $0; next }
tolower($0) ~ /(^|[^a-z0-9_])error([^a-z0-9_]|$)/ { ok = 0 }
END { flush() }
' build.log > good_defconfigs.txt












awk -v bad=bad_defconfigs.txt '
function flush(  i) {
    for (i = 1; i <= n; i++)
        if (i != u || ok) print blk[i]
        else print blk[i] > bad
    n = 0; u = 0
}
/^using[ \t]/   { flush(); blk[++n] = $0; u = n; ok = 1; next }
/^build for/    { blk[++n] = $0; next }
tolower($0) ~ /(^|[^a-z0-9_])error([^a-z0-9_]|$)/ { ok = 0 }
END { flush() }
' build.log > good_defconfigs.txt
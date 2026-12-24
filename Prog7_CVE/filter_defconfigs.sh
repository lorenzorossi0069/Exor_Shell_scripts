#!/bin/sh
# Keep only the "using <defconfig>" lines of builds that produced no errors,
# and every line starting with "build for" (the section headers of each tree).
#
# The result is saved next to the input, with "_FILTERED" added before the
# extension: dir/build.log -> dir/build_FILTERED.log, dir/build -> dir/build_FILTERED.
# An existing output file is overwritten.
#
# Every "using" line is kept, unless a line of its block contains the word
# "error" (warnings and other messages do not discard it). A "build for" line
# also ends the block of the "using" line before it, and is preceded by a blank
# line (except at the top of the output).
#
# Usage: filter_defconfigs.sh [-l] [-n] logfile
#   -l          accepted for compatibility: lenient is now the only behaviour
#   -n          print only the defconfig names ("build for" lines unchanged)

usage() {
    echo "Usage: $0 [-l] [-n] logfile" >&2
    exit 1
}

names=0

while getopts "lnh" opt; do
    case "$opt" in
        l) ;;   # lenient is the default; kept so old command lines still work
        n) names=1 ;;
        *) usage ;;
    esac
done
shift $((OPTIND - 1))

[ $# -eq 1 ] || usage
[ -f "$1" ] && [ -r "$1" ] || { echo "Error: cannot read '$1'" >&2; exit 1; }

# Output name: insert "_FILTERED" before the last extension of the file name
# (a leading dot, as in ".log", is not an extension).
base=${1##*/}
case "$base" in
    ?*.*) stem=${base%.*}; ext=".${base##*.}" ;;
    *)    stem=$base;      ext="" ;;
esac
output="${1%"$base"}${stem}_FILTERED${ext}"

run() {
    awk -v names="$names" '
        function out(line) {
            if (line == "") return
            if (names) sub(/^.*using[ \t]+/, "", line)
            print line
            printed = 1
        }
        /^([0-9]+:)?[ \t]*using[ \t]/ { out(p); p = $0; next }
        /^([0-9]+:)?[ \t]*build for/   { out(p); p = ""; if (printed) print ""; print; printed = 1; next }
        tolower($0) ~ /(^|[^a-z0-9_])error([^a-z0-9_]|$)/ { p = "" }
        END { out(p) }
    ' "$1"
}

run "$1" > "$output" || { rm -f "$output"; echo "Error: filtering failed" >&2; exit 1; }
echo "Saved to $output"


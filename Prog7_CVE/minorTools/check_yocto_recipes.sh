#!/usr/bin/env bash
#
# check_yocto_recipes.sh - check that the kernel recipes listed in
# file_listing_branches_and_recipes_for_YoctoBSP.md are present on each branch of yocto-meta-exorint.
#
# Read-only: each branch is read with "git cat-file" / "git ls-tree", never switched.
# It never fetches, commits or changes anything.
#
# Environment (for testing): YOCTO_LIST_MD = file with the branch/recipe table
# (default: file_listing_branches_and_recipes_for_YoctoBSP.md next to this script),
# YOCTO_REPO = the Yocto layer repo (default: yocto-meta-exorint next to this script).

set -u

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIST_MD=${YOCTO_LIST_MD:-$script_dir/file_listing_branches_and_recipes_for_YoctoBSP.md}
REPO=${YOCTO_REPO:-$script_dir/yocto-meta-exorint}
RECIPE_DIR=recipes-kernel/linux

usage() {
	cat <<EOF
Usage: $(basename "$0") [-r] [-a] [-h]

For each branch/recipe pair in the table of $(basename "$LIST_MD"), check that
$RECIPE_DIR/<recipe> exists on that branch of $(basename "$REPO").
Branches are read without switching (git cat-file), so the working tree is not touched.

Options:
  -r   check origin/<branch> instead of the local branch
       (as last fetched: run "git fetch" in $(basename "$REPO") first if needed)
  -a   also list, per branch, the other .bb files in $RECIPE_DIR that are not in the table
  -h   show this help

Exit status: 0 all recipes found, 1 some recipe or branch missing, 2 usage or setup error.
EOF
}

REMOTE=0
ALL=0
while getopts "rah" opt; do
	case $opt in
	r) REMOTE=1 ;;
	a) ALL=1 ;;
	h) usage; exit 0 ;;
	*) usage >&2; exit 2 ;;
	esac
done
shift $((OPTIND - 1))
[ $# -eq 0 ] || { usage >&2; exit 2; }

[ -f "$LIST_MD" ] || { echo "ERROR: $LIST_MD not found" >&2; exit 2; }
git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 ||
	{ echo "ERROR: '$REPO' is not a git repository" >&2; exit 2; }

mapfile -t PAIRS < <(sed -nE 's/^\|[[:space:]]*[0-9]+[[:space:]]*\|[[:space:]]*`([^`]+)`[[:space:]]*\|[[:space:]]*`([^`]+)`.*$/\1:\2/p' "$LIST_MD")
((${#PAIRS[@]})) || { echo "ERROR: no branch/recipe pairs found in $LIST_MD" >&2; exit 2; }

if [ -t 1 ]; then
	RED=$'\e[31m' GREEN=$'\e[32m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
	RED='' GREEN='' BOLD='' RESET=''
fi

# branches in table order, without repeats, and the recipes listed for each
declare -a branches=()
declare -A listed=()   # listed[branch] = " recipe1 recipe2 ... "
for p in "${PAIRS[@]}"; do
	b=${p%%:*} f=${p#*:}
	[ -n "${listed[$b]+x}" ] || { branches+=("$b"); listed[$b]=" "; }
	listed[$b]+="$f "
done

echo "${BOLD}Checking $RECIPE_DIR in $(basename "$REPO") ($( ((REMOTE)) && echo 'origin branches' || echo 'local branches'))${RESET}"
missing=0
for b in "${branches[@]}"; do
	ref=$b
	((REMOTE)) && ref=origin/$b
	if ! sha=$(git -C "$REPO" rev-parse --verify --quiet "$ref^{commit}"); then
		echo "${RED}MISSING branch${RESET}  $ref"
		missing=$((missing + 1))
		continue
	fi
	echo
	echo "${BOLD}$ref${RESET} (${sha:0:10})"
	for f in ${listed[$b]}; do
		if git -C "$REPO" cat-file -e "$ref:$RECIPE_DIR/$f" 2>/dev/null; then
			printf '  %sok%s       %s\n' "$GREEN" "$RESET" "$f"
		else
			printf '  %sMISSING%s  %s\n' "$RED" "$RESET" "$f"
			missing=$((missing + 1))
		fi
	done
	if ((ALL)); then
		while read -r path; do
			f=${path##*/}
			[[ $f == *.bb ]] || continue
			[[ ${listed[$b]} == *" $f "* ]] && continue
			printf '  other    %s\n' "$f"
		done < <(git -C "$REPO" ls-tree --name-only "$ref" "$RECIPE_DIR/")
	fi
done

echo
if ((missing)); then
	echo "${RED}$missing missing${RESET}"
	exit 1
fi
echo "${GREEN}All ${#PAIRS[@]} recipes found${RESET}"
exit 0

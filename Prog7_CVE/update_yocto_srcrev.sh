#!/usr/bin/env bash
#
# update_yocto_srcrev.sh - update the kernel SRCREV values in the Yocto BSP recipes.
#
# Inputs (next to this script):
#   file_listing_branches_and_recipes_for_YoctoBSP.md  which recipes to edit on which branch
#   commitChangesList.txt                              <repo> <branch> = from <pushed_commit> to <local_commit>
#                                                      (written by commitChangesList.sh; lines starting with # are comments)
#
# For each branch of yocto-meta-exorint listed in the table: git switch to it, git pull --rebase
# (a conflicting rebase is aborted and the branch skipped), and in each listed recipe
# (recipes-kernel/linux/<recipe>) read SRCNAME (once per file) and every SRCBRANCH[:x] / SRCREV[:x]
# pair (two consecutive lines). Find the line of commitChangesList.txt with repo = SRCNAME and
# branch = SRCBRANCH:
#   - SRCREV == pushed_commit -> after confirmation, SRCREV is set to local_commit
#   - SRCREV == local_commit  -> already updated, nothing to do
#   - otherwise: the recipe's history on the branch is searched for pushed_commit:
#       never found -> "NOT FOUND", probable mistake: exit 1 at once, nothing changed for it
#       found       -> the commit that changed it is reported (e.g. pulled in by git pull --rebase);
#                      the user chooses: replace SRCREV with local_commit, skip it, or exit
#   - no line in the commit list -> reported; the user chooses to exit or to skip it
# After the edits of a branch the user chooses: commit them, revert them and go on, or stop there.
# At the end (if the working tree is clean) the repo is switched back to its original branch.
#
# It never pushes. With -n (dry run) it reads the local branches with "git show" and changes nothing
# (no switch, no pull).
#
# Environment (for testing): YOCTO_LIST_MD, YOCTO_REPO, COMMIT_LIST override the default paths.

set -u

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIST_MD=${YOCTO_LIST_MD:-$script_dir/file_listing_branches_and_recipes_for_YoctoBSP.md}
REPO=${YOCTO_REPO:-$script_dir/yocto-meta-exorint}
COMMIT_LIST=${COMMIT_LIST:-$script_dir/commitChangesList.txt}
RECIPE_DIR=recipes-kernel/linux

usage() {
	cat <<EOF
Usage: $(basename "$0") [-n] [-c FILE] [-m MESSAGE] [-h]

Update SRCREV in the kernel recipes of $(basename "$REPO")/$RECIPE_DIR, on every branch listed in
$(basename "$LIST_MD"), from pushed_commit to local_commit as listed in
$(basename "$COMMIT_LIST"). Every change and every commit is confirmed first.
After each git switch it runs git pull --rebase; if that fails (a conflicting rebase is aborted)
the branch is reported and skipped.

Options:
  -n           dry run: read the local branches without switching or pulling, show what would
               change, change nothing
  -c FILE      commit list to use (default: $COMMIT_LIST)
  -m MESSAGE   commit message (default: built from the edited recipes, e.g.
               "Kernel TI / IMX / STM32 CVE update")
  -h           show this help

Before switching, $(basename "$REPO") must have no uncommitted changes to tracked files, no
merge/rebase/cherry-pick in progress, and no editor swap file (.*.swp) in $RECIPE_DIR.

Exit status: 0 done, 1 something was skipped or the user stopped, 2 usage or setup error,
             3 the user chose [e]xit at the "replace, skip or exit" question.
EOF
}

DRY=0
MSG=""
while getopts "nc:m:h" opt; do
	case $opt in
	n) DRY=1 ;;
	c) COMMIT_LIST=$OPTARG ;;
	m) MSG=$OPTARG ;;
	h) usage; exit 0 ;;
	*) usage >&2; exit 2 ;;
	esac
done
shift $((OPTIND - 1))
[ $# -eq 0 ] || { usage >&2; exit 2; }

if [ -t 1 ]; then
	RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
	RED='' GREEN='' YELLOW='' BOLD='' RESET=''
fi
die() { echo "${RED}ERROR:${RESET} $*" >&2; exit 2; }

# ask "question" -> 0 for yes; reads the answer from stdin (the terminal)
ask() {
	local a
	read -r -p "$1 [y/N] " a || return 1
	[[ $a == [yY]* ]]
}

# ---- inputs ----------------------------------------------------------------
[ -f "$LIST_MD" ] || die "$LIST_MD not found"
[ -f "$COMMIT_LIST" ] || die "$COMMIT_LIST not found (run commitChangesList.sh first)"
git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || die "'$REPO' is not a git repository"
REPO=$(cd "$REPO" && git rev-parse --show-toplevel) || die "cannot cd to $REPO"
cd "$REPO/$RECIPE_DIR" || die "cannot cd to $REPO/$RECIPE_DIR"
G() { git -C "$REPO" "$@"; } # git from the repo root (path-sensitive commands)

mapfile -t PAIRS < <(sed -nE 's/^\|[[:space:]]*[0-9]+[[:space:]]*\|[[:space:]]*`([^`]+)`[[:space:]]*\|[[:space:]]*`([^`]+)`.*$/\1:\2/p' "$LIST_MD")
((${#PAIRS[@]})) || die "no branch/recipe pairs found in $LIST_MD"
declare -a branches=()
declare -A recipes=() # recipes[branch] = "r1 r2 ..."
for p in "${PAIRS[@]}"; do
	b=${p%%:*} f=${p#*:}
	[ -n "${recipes[$b]+x}" ] || branches+=("$b")
	recipes[$b]+="$f "
done

# commit list: FROM[repo|branch] = pushed_commit, TO[repo|branch] = local_commit
declare -A FROM=() TO=()
n=0
while IFS= read -r l; do
	n=$((n + 1))
	[[ $l =~ ^[[:space:]]*(#|$) ]] && continue
	if [[ $l =~ ^([^[:space:]]+)[[:space:]]+([^[:space:]]+)[[:space:]]*=[[:space:]]*from[[:space:]]+([0-9a-f]{40})[[:space:]]+to[[:space:]]+([0-9a-f]{40}) ]]; then
		k="${BASH_REMATCH[1]}|${BASH_REMATCH[2]}"
		FROM[$k]=${BASH_REMATCH[3]}
		TO[$k]=${BASH_REMATCH[4]}
	else
		echo "${YELLOW}WARNING:${RESET} $(basename "$COMMIT_LIST"):$n not usable, ignored: $l" >&2
	fi
done <"$COMMIT_LIST"
((${#FROM[@]})) || die "no usable lines in $COMMIT_LIST"

# ---- safety checks and restore of the original branch -----------------------
orig_branch=$(git symbolic-ref --quiet --short HEAD || true)
orig_sha=$(git rev-parse HEAD)
if ((!DRY)); then
	git diff --quiet HEAD -- || die "$REPO has uncommitted changes to tracked files; commit or stash them first"
	for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer rebase-merge rebase-apply; do
		[ -e "$REPO/$(G rev-parse --git-path "$f")" ] && die "$REPO has a merge/rebase/cherry-pick in progress ($f)"
	done
	swp=$(cd "$REPO" && find "$RECIPE_DIR" -maxdepth 1 -name '.*.sw?' | tr '\n' ' ')
	[ -z "$swp" ] || die "editor swap file(s) found: $swp(a recipe is open in an editor?); close it or remove the swap file first"
fi

restore() {
	((DRY)) && return
	if ! git diff --quiet HEAD --; then
		echo "${YELLOW}Uncommitted changes left on $(git symbolic-ref --quiet --short HEAD || git rev-parse --short HEAD): not switching back${RESET}" >&2
		return
	fi
	if [ -n "$orig_branch" ]; then
		[ "$(git symbolic-ref --quiet --short HEAD || true)" = "$orig_branch" ] && return
		echo "Switching back to $orig_branch" >&2
		git switch -q "$orig_branch" || echo "WARNING: could not switch back to $orig_branch" >&2
	else
		[ "$(git rev-parse HEAD)" = "$orig_sha" ] && return
		git switch -q --detach "$orig_sha" || echo "WARNING: could not switch back to $orig_sha" >&2
	fi
}
trap restore EXIT
trap 'exit 130' INT TERM

# ---- work ------------------------------------------------------------------
problems=0
problem() { # message; asks whether to exit
	problems=$((problems + 1))
	echo "  ${RED}$*${RESET}"
	((DRY)) && return
	if ask "  Exit now for further checks? (no = skip it and go on)"; then
		exit 1
	fi
}

# srcrev_history branch path sfx pushed rev: SRCREV is not pushed_commit; tell whether pushed_commit
# was in this recipe before on this branch, and which commit changed it, when and by whom.
# If pushed_commit never appears in the recipe's history, it exits (exit 1): there may be a mistake.
srcrev_history() {
	local b=$1 path=$2 sfx=$3 pushed=$4 rev=$5 c info old new
	# newest commit of the branch that added or removed the string "<pushed>" in the recipe
	c=$(G log -1 --format=%H -S"\"$pushed\"" "$b" -- "$path")
	if [ -z "$c" ]; then
		# never pinned by this recipe on this branch: probably a mistake (wrong commit list,
		# wrong repo/branch pair, ...), so stop here
		echo "  ${RED}pushed_commit $pushed NOT FOUND: it never appears in the history of $path on $b${RESET}"
		echo "  ${RED}There may be a mistake (commitChangesList.txt out of date or wrong?): exiting for further checks${RESET}"
		exit 1
	fi
	if G show "$c:$path" 2>/dev/null | grep -q "\"$pushed\""; then
		# that commit added it and no later commit removed it, but it is not on the SRCREV line now
		info=$(G log -1 --date=format:'%Y-%m-%d %H:%M' --format='%h on %cd by %an: %s' "$c")
		echo "  ${YELLOW}pushed_commit $pushed is in $path (added by $info), but not as SRCREV$sfx${RESET}"
		return
	fi
	info=$(G log -1 --date=format:'%Y-%m-%d %H:%M' --format='%h on %cd by %an: %s' "$c")
	old=$(G show "$c^:$path" 2>/dev/null | grep -m1 -E "^SRCREV${sfx}[[:space:]]*=" | sed -E 's/.*"([^"]*)".*/\1/')
	new=$(G show "$c:$path" 2>/dev/null | grep -m1 -E "^SRCREV${sfx}[[:space:]]*=" | sed -E 's/.*"([^"]*)".*/\1/')
	echo "  ${YELLOW}SRCREV$sfx was pushed_commit $pushed in earlier commits of $b;"
	echo "  it changed${old:+ from $old}${new:+ to $new} in commit $info${RESET}"
	if [ -n "$before_pull" ] && ! G merge-base --is-ancestor "$c" "$before_pull"; then
		echo "  ${YELLOW}(that commit came in with this git pull --rebase)${RESET}"
	fi
	[ "$new" = "$rev" ] || echo "  ${YELLOW}(later commits changed it again: it is $rev now)${RESET}"
}

# label used in the default commit message
label() {
	case $1 in
	linux-ti*) echo TI ;;
	linux-imx*) echo IMX ;;
	linux-stm*) echo STM32 ;;
	*) echo "${1%%_*}" ;;
	esac
}

for b in "${branches[@]}"; do
	echo
	echo "${BOLD}==== $b${RESET}"
	git rev-parse --verify --quiet "$b^{commit}" >/dev/null || { problem "branch $b not found"; continue; }
	before_pull=""
	if ((!DRY)); then
		git switch -q "$b" || die "git switch $b failed"
		before_pull=$(G rev-parse HEAD)
		echo "git pull --rebase"
		if ! G pull --rebase; then
			if [ -e "$REPO/$(G rev-parse --git-path rebase-merge)" ] ||
				[ -e "$REPO/$(G rev-parse --git-path rebase-apply)" ]; then
				echo "Rebase stopped: aborting it, $b is left as before the pull" >&2
				G rebase --abort
			fi
			problem "git pull --rebase failed on $b: branch skipped"
			continue
		fi
	fi
	changed=()

	for f in ${recipes[$b]}; do
		path=$RECIPE_DIR/$f
		echo "${BOLD}-- $f${RESET}"
		if ((DRY)); then
			content=$(git show "$b:$path" 2>/dev/null) || { problem "$path not found on $b"; continue; }
		else
			[ -f "$REPO/$path" ] || { problem "$path not found on $b"; continue; }
			content=$(cat "$REPO/$path")
		fi
		mapfile -t lines <<<"$content"

		# SRCNAME: exactly once
		names=()
		for ((i = 0; i < ${#lines[@]}; i++)); do
			[[ ${lines[i]} =~ ^SRCNAME[[:space:]]*=[[:space:]]*\"([^\"]*)\" ]] && names+=("${BASH_REMATCH[1]}")
		done
		if ((${#names[@]} != 1)); then
			problem "SRCNAME found ${#names[@]} times (expected once)"
			continue
		fi
		repo=${names[0]}
		echo "  SRCNAME = \"$repo\""

		# SRCBRANCH[:x] immediately followed by SRCREV[:x]
		npairs=0
		for ((i = 0; i < ${#lines[@]}; i++)); do
			[[ ${lines[i]} =~ ^SRCBRANCH(:[^[:space:]=]+)?[[:space:]]*=[[:space:]]*\"([^\"]*)\" ]] || continue
			sfx=${BASH_REMATCH[1]} branch=${BASH_REMATCH[2]}
			j=$((i + 1))
			if ! [[ ${lines[j]:-} =~ ^SRCREV${sfx}[[:space:]]*=[[:space:]]*\"([0-9a-f]+)\" ]]; then
				problem "line $((i + 1)): SRCBRANCH$sfx not followed by SRCREV$sfx"
				continue
			fi
			rev=${BASH_REMATCH[1]}
			npairs=$((npairs + 1))
			k="$repo|$branch"
			echo "  SRCBRANCH$sfx = \"$branch\"  SRCREV$sfx = \"$rev\""
			if [ -z "${FROM[$k]+x}" ]; then
				problem "no line for repo '$repo' branch '$branch' in $(basename "$COMMIT_LIST")"
				continue
			fi
			pushed=${FROM[$k]} local=${TO[$k]}
			if [ "$rev" = "$local" ]; then
				echo "  ${GREEN}already at local_commit, nothing to do${RESET}"
				continue
			fi
			if [ "$rev" != "$pushed" ]; then
				# exits if pushed_commit never appears in the recipe's history (probable mistake);
				# otherwise it reports the commit that changed it (e.g. pulled in by git pull --rebase)
				srcrev_history "$b" "$path" "$sfx" "$pushed" "$rev"
				echo "  ${YELLOW}line $((j + 1)): SRCREV$sfx is $rev, not pushed_commit $pushed${RESET}"
				if ((DRY)); then
					echo "  ${YELLOW}(a real run asks: replace it with local_commit $local, skip it, or exit)${RESET}"
					problems=$((problems + 1))
					continue
				fi
				while :; do
					read -r -p "  [r]eplace SRCREV$sfx $rev with local_commit $local, [s]kip it, or [e]xit? " a || a=e
					case $a in
					r*)
						sed -i "$((j + 1))s/\"$rev\"/\"$local\"/" "$REPO/$path"
						changed+=("$f")
						echo "  ${GREEN}changed${RESET}"
						break
						;;
					s*) echo "  not changed"; problems=$((problems + 1)); break ;;
					e*) echo "  Exiting for further checks"; exit 3 ;;
					esac
				done
				continue
			fi
			echo "  ${YELLOW}line $((j + 1)): SRCREV$sfx from $pushed to $local${RESET}"
			((DRY)) && continue
			if ask "  Change SRCREV$sfx from $pushed to $local?"; then
				sed -i "$((j + 1))s/\"$pushed\"/\"$local\"/" "$REPO/$path"
				changed+=("$f")
				echo "  ${GREEN}changed${RESET}"
			else
				echo "  not changed"
				problems=$((problems + 1))
			fi
		done
		((npairs)) || problem "no SRCBRANCH/SRCREV pair found"
	done

	((DRY)) && continue
	git diff --quiet HEAD -- && continue

	# commit, revert, or stop: the next git switch needs a clean tree
	G --no-pager diff --stat
	if [ -n "$MSG" ]; then
		msg=$MSG
	else
		labels=()
		for f in $(printf '%s\n' "${changed[@]}" | sort -u); do labels+=("$(label "$f")"); done
		# order TI / IMX / STM32, as in the existing commits
		ordered=()
		for x in TI IMX STM32; do [[ " ${labels[*]} " == *" $x "* ]] && ordered+=("$x"); done
		for x in "${labels[@]}"; do [[ " ${ordered[*]} " == *" $x "* ]] || ordered+=("$x"); done
		msg="Kernel $(printf '%s / ' "${ordered[@]}" | sed 's| / $||') CVE update"
	fi
	while :; do
		read -r -p "On $b: [c]ommit as \"$msg\", [r]evert these changes and go on, or [s]top here? " a || a=s
		case $a in
		c*) G commit -q -m "$msg" -- "$RECIPE_DIR" && echo "${GREEN}committed $(G rev-parse --short HEAD)${RESET}"; break ;;
		r*) G restore -- "$RECIPE_DIR" && echo "reverted"; problems=$((problems + 1)); break ;;
		s*) echo "Stopping: the changes stay uncommitted on $b"; exit 1 ;;
		esac
	done
done

echo
if ((problems)); then
	echo "${YELLOW}$problems item(s) skipped or not changed${RESET}"
	exit 1
fi
echo "${GREEN}Done${RESET}"
exit 0

#!/usr/bin/env bash
#
# releaseKernelsAndRecipes.sh - push the kernel branches, then point the Yocto recipes to them and
# push the recipes. One script for the sequence commitChangesList.sh, pushAllKernels.sh,
# update_yocto_srcrev.sh, pushAllRecipes.sh:
#
#   step 1  record pushed_commit -> local_commit of every kernel repo/branch in commitChangesList.txt
#   step 2  push the kernel branches
#   step 3  in the Yocto recipes, move SRCREV from pushed_commit to local_commit, and commit
#   step 4  push the Yocto branches
#
# - All repos (kernels and Yocto) are checked before anything is done.
# - Each repo is fetched once. A branch is switched to and rebased (git pull --rebase) only if origin
#   has commits it does not have; a conflicting rebase is aborted and the branch is left out.
# - A SRCREV is only ever set to a commit that is on origin, and a Yocto branch is not pushed if one
#   of its listed recipes pins a commit that is not on origin.
# - It can be stopped and run again: pairs already pushed keep their pushed_commit in
#   commitChangesList.txt, so the recipes can still be updated.
# At the end (also on error or Ctrl-C) every repo is switched back to its original branch.
#
# Environment (for testing): CVE_LIST_MD, YOCTO_LIST_MD, YOCTO_REPO, COMMIT_LIST override the paths.

set -u

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
KERNEL_MD=${CVE_LIST_MD:-$script_dir/file_listing_repos_and_branches_for_Kernel.md}
YOCTO_MD=${YOCTO_LIST_MD:-$script_dir/file_listing_branches_and_recipes_for_YoctoBSP.md}
YREPO=${YOCTO_REPO:-$script_dir/yocto-meta-exorint}
COMMIT_LIST=${COMMIT_LIST:-$script_dir/commitChangesList.txt}
RECIPE_DIR=recipes-kernel/linux

usage() {
	cat <<EOF
Usage: $(basename "$0") [-n] [-y] [-o FILE] [-m MESSAGE] [-h]

  1. record pushed_commit -> local_commit of every kernel repo/branch pair
  2. push the kernel branches
  3. in the Yocto recipes, move SRCREV from pushed_commit to local_commit, and commit
  4. push the Yocto branches
Pairs come from $(basename "$KERNEL_MD"),
recipes from $(basename "$YOCTO_MD").

Options:
  -n           dry run: show what would be done, from the local branches and origin as last
               fetched; no fetch, switch, commit or push, and no file written
  -y           do not ask the routine questions (push, commit). Anything unusual is still asked:
               a failed branch, an unexpected SRCREV, something skipped in the step before
  -o FILE      commit list to write (default: $COMMIT_LIST)
  -m MESSAGE   commit message for the recipes (default: built from the edited recipes, e.g.
               "Kernel TI / IMX / STM32 CVE update")
  -h           show this help

Answering q (or end of input) stops the script; run it again to go on from there.

Exit status: 0 all done, 1 something failed or was skipped, 2 usage or setup error (nothing was
done), 3 stopped by the user.
EOF
}

DRY=0 YES=0 MSG=""
while getopts "nyo:m:h" opt; do
	case $opt in
	n) DRY=1 ;;
	y) YES=1 ;;
	o) COMMIT_LIST=$OPTARG ;;
	m) MSG=$OPTARG ;;
	h) usage; exit 0 ;;
	*) usage >&2; exit 2 ;;
	esac
done
shift $((OPTIND - 1))
[ $# -eq 0 ] || { usage >&2; exit 2; }
[[ $COMMIT_LIST == /* ]] || COMMIT_LIST=$PWD/$COMMIT_LIST

if [ -t 1 ]; then
	RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
	RED='' GREEN='' YELLOW='' BOLD='' RESET=''
fi

# ---- helpers ---------------------------------------------------------------
die() { echo "${RED}ERROR:${RESET} $*" >&2; exit 2; }

problems=0
problem() { problems=$((problems + 1)); echo "  ${RED}$*${RESET}"; }

declare -a report=()
result() { report+=("$(printf '%-12s %-28s %s' "$1" "$2" "$3")"); }

stop() { echo "${YELLOW}Stopped by the user; run the script again to go on from here${RESET}"; finish 3; }

finish() { # exit status
	if ((${#report[@]})); then
		echo
		echo "${BOLD}Summary${RESET}"
		printf '  %s\n' "${report[@]}"
	fi
	((problems)) && echo "${YELLOW}$problems item(s) failed or skipped${RESET}"
	exit "$1"
}

# choose LETTERS QUESTION -> ANSWER = one of LETTERS; end of input = q
choose() {
	local a
	while :; do
		read -r -p "$2 " a || { echo; a=q; }
		ANSWER=${a:0:1}
		[[ -n $ANSWER && $1 == *"$ANSWER"* ]] && return
	done
}

# go_on QUESTION: always asked, also with -y; anything but yes stops the script
go_on() {
	((DRY)) && return
	choose ynq "${YELLOW}$1${RESET} [y]es, [n]o = stop here?"
	[ "$ANSWER" = y ] || stop
}

table() { # file -> "col2:col3" of each row: | <n> | `<col2>` | `<col3>` |
	sed -nE 's/^\|[[:space:]]*[0-9]+[[:space:]]*\|[[:space:]]*`([^`]+)`[[:space:]]*\|[[:space:]]*`([^`]+)`.*$/\1:\2/p' "$1"
}

has() { git -C "$1" rev-parse --verify --quiet "$2" >/dev/null; } # repo ref
sha() { git -C "$1" rev-parse --verify --quiet "$2^{commit}"; }    # repo ref
count() { git -C "$1" rev-list --count "$2"; }                      # repo range
on_origin() { git -C "$1" merge-base --is-ancestor "$3" "refs/remotes/origin/$2" 2>/dev/null; } # repo branch commit

in_progress() { # repo -> prints the operation in progress, if any
	local d f
	d=$(git -C "$1" rev-parse --absolute-git-dir)
	for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer rebase-merge rebase-apply BISECT_LOG; do
		[ -e "$d/$f" ] && { echo "$f"; return 0; }
	done
	return 1
}

# sync repo branch: bring in the commits of origin (already fetched). Without any, nothing to do,
# so the branch is not even checked out: switching a kernel tree is slow and touches many files.
sync() {
	local r=$1 b=$2
	(($(count "$r" "refs/heads/$b..refs/remotes/origin/$b") == 0)) && return 0
	((DRY)) && { echo "  ${YELLOW}origin has moved: a real run rebases $b (new hashes)${RESET}"; return 0; }
	echo "  origin has moved: git switch $b, git pull --rebase"
	git -C "$r" switch -q "$b" || return 1
	git -C "$r" pull --rebase && return 0
	case $(in_progress "$r") in
	rebase-*)
		echo "  Rebase stopped: aborting it, $b is left as before the pull"
		git -C "$r" rebase --abort
		;;
	esac
	return 1
}

# ---- inputs ----------------------------------------------------------------
cd "$script_dir" || exit 2
[ -f "$KERNEL_MD" ] || die "$KERNEL_MD not found"
[ -f "$YOCTO_MD" ] || die "$YOCTO_MD not found"
mapfile -t PAIRS < <(table "$KERNEL_MD")
((${#PAIRS[@]})) || die "no repo/branch pairs found in $KERNEL_MD"
mapfile -t rows < <(table "$YOCTO_MD")
((${#rows[@]})) || die "no branch/recipe pairs found in $YOCTO_MD"
declare -a ybranches=()
declare -A recipes=() # recipes[branch] = "r1 r2 ..."
for p in "${rows[@]}"; do
	b=${p%%:*}
	[ -n "${recipes[$b]+x}" ] || ybranches+=("$b")
	recipes[$b]+="${p#*:} "
done

# ---- every repo must be ready, before anything is done -----------------------
declare -A orig_branch=() orig_sha=()
declare -a repos=() # kernel repos, each once
unsafe=0
notready() { echo "${RED}ERROR:${RESET} $*" >&2; unsafe=1; }

check_repo() {
	local r=$1 op
	git -C "$r" rev-parse --git-dir >/dev/null 2>&1 || die "'$r' is not a git repository"
	orig_sha[$r]=$(git -C "$r" rev-parse HEAD)
	orig_branch[$r]=$(git -C "$r" symbolic-ref --quiet --short HEAD || true)
	[ -z "$(git -C "$r" status --porcelain --untracked-files=no)" ] ||
		notready "$r has staged or modified tracked files not committed"
	op=$(in_progress "$r") && notready "$r has a merge/rebase/cherry-pick/revert/bisect in progress ($op)"
}
check_branch() {
	local up
	has "$1" "refs/heads/$2" || { notready "$1 has no local branch $2"; return; }
	up=$(git -C "$1" rev-parse --abbrev-ref "$2@{upstream}" 2>/dev/null) || up=none
	[ "$up" = "origin/$2" ] || notready "$1 branch $2 does not track origin/$2 (upstream: $up)"
}

for p in "${PAIRS[@]}"; do
	r=${p%%:*}
	[ -n "${orig_sha[$r]:-}" ] || { check_repo "$r"; repos+=("$r"); }
	check_branch "$r" "${p#*:}"
done
check_repo "$YREPO"
for b in "${ybranches[@]}"; do check_branch "$YREPO" "$b"; done
if [ -d "$YREPO/$RECIPE_DIR" ]; then
	swp=$(find "$YREPO/$RECIPE_DIR" -maxdepth 1 -name '.*.sw?' -printf '%f ')
	[ -z "$swp" ] || notready "editor swap file(s) in $YREPO/$RECIPE_DIR: $swp(is a recipe open in an editor?)"
fi
((unsafe)) && die "not ready: fix the above first. Nothing was done."
echo "${GREEN}All repos ready${RESET}"

restore() {
	((DRY)) && return
	local r
	for r in "${!orig_sha[@]}"; do
		if [ -n "${orig_branch[$r]}" ]; then
			[ "$(git -C "$r" symbolic-ref --quiet --short HEAD || true)" = "${orig_branch[$r]}" ] && continue
		else
			[ "$(git -C "$r" rev-parse HEAD)" = "${orig_sha[$r]}" ] && continue
		fi
		if [ -n "$(git -C "$r" status --porcelain --untracked-files=no)" ]; then
			echo "${YELLOW}WARNING: $(basename "$r") has uncommitted changes: not switched back${RESET}" >&2
			continue
		fi
		echo "Switching $(basename "$r") back to ${orig_branch[$r]:-detached ${orig_sha[$r]:0:10}}" >&2
		if [ -n "${orig_branch[$r]}" ]; then
			git -C "$r" switch -q "${orig_branch[$r]}"
		else
			git -C "$r" switch -q --detach "${orig_sha[$r]}"
		fi || echo "WARNING: could not switch $r back" >&2
	done
}
trap restore EXIT
trap 'exit 130' INT TERM

# ==== step 1: pushed_commit -> local_commit of every kernel pair ===============
echo
echo "${BOLD}==== Step 1: kernel commits to push${RESET}"

# list of the previous run: tells which pushed_commit the recipes still have, if the kernels
# were pushed but the recipes were not updated
declare -A PREV_FROM=() PREV_TO=()
if [ -f "$COMMIT_LIST" ]; then
	while IFS= read -r l; do
		[[ $l =~ ^([^#[:space:]][^[:space:]]*)[[:space:]]+([^[:space:]]+)[[:space:]]*=[[:space:]]*from[[:space:]]+([0-9a-f]{40})[[:space:]]+to[[:space:]]+([0-9a-f]{40}) ]] || continue
		k="${BASH_REMATCH[1]}|${BASH_REMATCH[2]}"
		PREV_FROM[$k]=${BASH_REMATCH[3]} PREV_TO[$k]=${BASH_REMATCH[4]}
	done <"$COMMIT_LIST"
fi

declare -A fetch_failed=()
if ((!DRY)); then
	for r in "${repos[@]}"; do
		echo "git fetch: $r"
		git -C "$r" fetch origin || fetch_failed[$r]=1
	done
fi

wr=6 wb=6 # column widths: at least "# repo" and "branch"
for p in "${PAIRS[@]}"; do
	r=${p%%:*} b=${p#*:}
	((${#r} > wr)) && wr=${#r}
	((${#b} > wb)) && wb=${#b}
done
row() { printf "%-${wr}s  %-${wb}s = %s" "$1" "$2" "$3"; }

declare -A FROM=() TO=() AHEAD=()
declare -a list=("$(row '# repo' branch "$(printf 'from %-40s to %s' pushed_commit local_commit)")")
step_start=$problems
for p in "${PAIRS[@]}"; do
	r=${p%%:*} b=${p#*:} k="${p%%:*}|${p#*:}"
	if [ -n "${fetch_failed[$r]:-}" ]; then
		problem "$r $b: git fetch failed"
		list+=("$(row "$r" "$b" "ERROR: git fetch failed")")
		result "$r" "$b" "${RED}NOT PUSHED: git fetch failed${RESET}"
		continue
	fi
	if ! sync "$r" "$b"; then
		problem "$r $b: git switch or git pull --rebase failed"
		list+=("$(row "$r" "$b" "ERROR: git pull --rebase failed")")
		result "$r" "$b" "${RED}NOT PUSHED: git pull --rebase failed${RESET}"
		continue
	fi
	FROM[$k]=$(sha "$r" "refs/remotes/origin/$b")
	TO[$k]=$(sha "$r" "refs/heads/$b")
	AHEAD[$k]=$(count "$r" "${FROM[$k]}..${TO[$k]}")
	note=""
	if ((AHEAD[$k] == 0)); then
		TO[$k]=${FROM[$k]} # differs only in a dry run, when the branch is just behind
		note="   # nothing to push"
		if [ "${PREV_TO[$k]:-}" = "${TO[$k]}" ] && [ "${PREV_FROM[$k]}" != "${TO[$k]}" ]; then
			FROM[$k]=${PREV_FROM[$k]}
			note="   # already pushed by an earlier run"
		fi
	fi
	list+=("$(row "$r" "$b" "from ${FROM[$k]} to ${TO[$k]}$note")")
done
printf '%s\n' "${list[@]}"

# before the list is overwritten: a failed pair would lose its line of the previous run
((problems > step_start)) && go_on "$((problems - step_start)) kernel pair(s) failed. Go on without them?"
if ((!DRY)); then
	printf '%s\n' "${list[@]}" >"$COMMIT_LIST.tmp" && mv "$COMMIT_LIST.tmp" "$COMMIT_LIST" ||
		die "cannot write $COMMIT_LIST"
	echo "Saved to $COMMIT_LIST"
fi

# ==== step 2: push the kernels ==================================================
echo
echo "${BOLD}==== Step 2: push the kernels${RESET}"

# push_branch repo label branch: shows the commits, asks, pushes. 0 = pushed, 1 = not pushed
push_branch() {
	local r=$1 name=$2 b=$3 n
	n=$(count "$r" "refs/remotes/origin/$b..refs/heads/$b")
	git -C "$r" --no-pager log --oneline "refs/remotes/origin/$b..refs/heads/$b"
	if ((DRY)); then
		result "$name" "$b" "dry run: $n commit(s) to push"
		return 0
	fi
	if ((!YES)); then
		choose psq "Push these $n commit(s) to origin/$b? [p]ush, [s]kip, [q]uit"
		case $ANSWER in
		q) result "$name" "$b" "${YELLOW}NOT PUSHED: stopped here${RESET}"; stop ;;
		s)
			problem "$name $b not pushed"
			result "$name" "$b" "${YELLOW}NOT PUSHED: skipped${RESET}"
			return 1
			;;
		esac
	fi
	# explicit refs: the branch is usually not checked out. Never forced: if origin has moved since
	# the fetch, the push is refused
	if git -C "$r" push origin "refs/heads/$b:refs/heads/$b"; then
		result "$name" "$b" "${GREEN}pushed $n commit(s), now at $(git -C "$r" rev-parse --short=12 "refs/heads/$b")${RESET}"
		return 0
	fi
	problem "$name $b: git push failed"
	result "$name" "$b" "${RED}NOT PUSHED: git push failed${RESET}"
	return 1
}

declare -A READY=() # READY[repo|branch]: local_commit is on origin, the recipes can use it
step_start=$problems
for p in "${PAIRS[@]}"; do
	r=${p%%:*} b=${p#*:} k="${p%%:*}|${p#*:}"
	[ -n "${TO[$k]:-}" ] || continue
	echo "${BOLD}-- $r  $b${RESET}"
	if ((AHEAD[$k] == 0)); then
		echo "nothing to push"
		result "$r" "$b" "nothing to push"
		READY[$k]=1
	elif push_branch "$r" "$r" "$b"; then
		if ((DRY)) || on_origin "$r" "$b" "${TO[$k]}"; then
			READY[$k]=1
		else
			problem "$r $b: local_commit ${TO[$k]} is not on origin after the push"
		fi
	fi
done
((problems > step_start)) &&
	go_on "$((problems - step_start)) kernel pair(s) not pushed: their SRCREV will not change. Go on with the recipes?"

# ==== step 3: SRCREV of the recipes ==============================================
echo
echo "${BOLD}==== Step 3: update SRCREV in the recipes${RESET}"
Y() { git -C "$YREPO" "$@"; }

# read_recipe branch file -> R_NAME = SRCNAME; R_LINE, R_SFX, R_BRANCH, R_REV = one entry per
# SRCBRANCH[:x] immediately followed by SRCREV[:x]; R_ERR = what is wrong, if anything.
# Reads the committed file, so the branch need not be checked out.
read_recipe() {
	local content i names=() lines=() sfx br
	R_NAME="" R_LINE=() R_SFX=() R_BRANCH=() R_REV=() R_ERR=()
	content=$(Y show "refs/heads/$1:$RECIPE_DIR/$2" 2>/dev/null) || { R_ERR+=("$2 not found on $1"); return; }
	mapfile -t lines <<<"$content"
	for ((i = 0; i < ${#lines[@]}; i++)); do
		if [[ ${lines[i]} =~ ^SRCNAME[[:space:]]*=[[:space:]]*\"([^\"]*)\" ]]; then
			names+=("${BASH_REMATCH[1]}")
		elif [[ ${lines[i]} =~ ^SRCBRANCH(:[^[:space:]=]+)?[[:space:]]*=[[:space:]]*\"([^\"]*)\" ]]; then
			sfx=${BASH_REMATCH[1]} br=${BASH_REMATCH[2]}
			if [[ ${lines[i + 1]:-} =~ ^SRCREV${sfx}[[:space:]]*=[[:space:]]*\"([0-9a-f]+)\" ]]; then
				R_LINE+=($((i + 2))) R_SFX+=("$sfx") R_BRANCH+=("$br") R_REV+=("${BASH_REMATCH[1]}")
			else
				R_ERR+=("line $((i + 1)): SRCBRANCH$sfx not followed by SRCREV$sfx")
			fi
		fi
	done
	((${#names[@]} == 1)) || { R_ERR+=("SRCNAME found ${#names[@]} times (expected once)"); R_LINE=(); return; }
	R_NAME=${names[0]}
	((${#R_LINE[@]} + ${#R_ERR[@]})) || R_ERR+=("no SRCBRANCH/SRCREV pair found")
}

# unexpected branch file suffix rev repo kbranch pushed local: SRCREV is not pushed_commit. Tells why,
# and asks. 0 = replace it, 1 = leave it. If it can be explained neither by the recipe's history nor by
# the kernel's, there is probably a mistake: the script stops.
unexpected() {
	local b=$1 path=$RECIPE_DIR/$2 sfx=$3 rev=$4 r=$5 kb=$6 pushed=$7 local=$8 c explained=0
	echo "  ${YELLOW}SRCREV$sfx is $rev, not pushed_commit $pushed${RESET}"
	if git -C "$r" merge-base --is-ancestor "$rev" "$local" 2>/dev/null; then
		echo "  ${YELLOW}it is an older commit of $r $kb, $(count "$r" "$rev..$local") commit(s) before local_commit${RESET}"
		explained=1
	fi
	c=$(Y log -1 --format=%H -S"\"$pushed\"" "refs/heads/$b" -- "$path")
	if [ -n "$c" ]; then
		echo "  ${YELLOW}pushed_commit was last added or removed in this recipe by $(Y log -1 --date=format:'%Y-%m-%d %H:%M' --format='%h on %cd by %an: %s' "$c")${RESET}"
		explained=1
	fi
	if ((!explained)); then
		problem "it is not a commit of $r $kb before local_commit, and pushed_commit was never in this recipe: probable mistake"
		((DRY)) && return 1
		echo "  Exiting for further checks; nothing was changed on $b"
		finish 1
	fi
	((DRY)) && { echo "  (a real run asks: replace it with $local, skip it, or quit)"; return 1; }
	choose rsq "  [r]eplace it with local_commit $local, [s]kip it, or [q]uit?"
	case $ANSWER in
	r) return 0 ;;
	q) stop ;;
	esac
	problem "$2 SRCREV$sfx on $b not changed"
	return 1
}

message() { # recipe files... -> commit message
	local f x labels=" " ordered=()
	[ -n "$MSG" ] && { echo "$MSG"; return; }
	for f in "$@"; do
		case $f in
		linux-ti*) x=TI ;;
		linux-imx*) x=IMX ;;
		linux-stm*) x=STM32 ;;
		*) x=${f%%_*} ;;
		esac
		[[ $labels == *" $x "* ]] || labels+="$x "
	done
	for x in TI IMX STM32; do [[ $labels == *" $x "* ]] && ordered+=("$x"); done
	for x in $labels; do [[ " ${ordered[*]} " == *" $x "* ]] || ordered+=("$x"); done
	x=$(printf ' / %s' "${ordered[@]}")
	echo "Kernel ${x:3} CVE update"
}

if ((!DRY)); then
	echo "git fetch: $(basename "$YREPO")"
	if ! Y fetch origin; then
		problem "git fetch failed: recipes not updated"
		finish 1
	fi
fi

declare -A left_out=() # Yocto branches not to push
step_start=$problems
for b in "${ybranches[@]}"; do
	echo "${BOLD}-- $b${RESET}"
	if ! sync "$YREPO" "$b"; then
		problem "$b: git switch or git pull --rebase failed, branch left out"
		left_out[$b]="git pull --rebase failed"
		continue
	fi

	# all the changes of the branch are collected first, then confirmed and written together
	edits=() # "file line from to suffix"
	for f in ${recipes[$b]}; do
		read_recipe "$b" "$f"
		for e in "${R_ERR[@]}"; do problem "$f: $e"; done
		for ((i = 0; i < ${#R_LINE[@]}; i++)); do
			k="$R_NAME|${R_BRANCH[i]}" rev=${R_REV[i]} what="$f SRCREV${R_SFX[i]} ($R_NAME ${R_BRANCH[i]})"
			if [ -z "${TO[$k]:-}" ]; then
				problem "$what: pair not in the list of step 1, or failed there"
			elif [ "$rev" = "${TO[$k]}" ]; then
				echo "  $what: ${GREEN}already at local_commit${RESET}"
			elif [ -z "${READY[$k]:-}" ]; then
				problem "$what: kernel branch not pushed, left as it is"
			else
				echo "  $what:"
				echo "      from $rev"
				echo "      to   ${TO[$k]}"
				if [ "$rev" != "${FROM[$k]}" ]; then
					unexpected "$b" "$f" "${R_SFX[i]}" "$rev" "$R_NAME" "${R_BRANCH[i]}" "${FROM[$k]}" "${TO[$k]}" || continue
				fi
				edits+=("$f ${R_LINE[i]} $rev ${TO[$k]} ${R_SFX[i]}")
			fi
		done
	done
	((${#edits[@]})) || continue
	mapfile -t files < <(printf '%s\n' "${edits[@]}" | cut -d' ' -f1 | sort -u)
	msg=$(message "${files[@]}")
	if ((DRY)); then
		echo "  dry run: ${#edits[@]} change(s) to commit as \"$msg\""
		continue
	fi

	ANSWER=c
	((YES)) || choose cosq "On $b, commit these ${#edits[@]} change(s) as \"$msg\"? [c]ommit all, choose [o]ne by one, [s]kip, [q]uit"
	case $ANSWER in
	q) stop ;;
	s) problem "$b: ${#edits[@]} change(s) not made"; continue ;;
	o)
		chosen=()
		for e in "${edits[@]}"; do
			read -r f ln from to sfx <<<"$e"
			choose ynq "  $f SRCREV$sfx from $from to $to? [y]es, [n]o, [q]uit"
			case $ANSWER in
			y) chosen+=("$e") ;;
			n) problem "$f SRCREV$sfx on $b not changed" ;;
			q) stop ;;
			esac
		done
		edits=("${chosen[@]}")
		((${#edits[@]})) || continue
		mapfile -t files < <(printf '%s\n' "${edits[@]}" | cut -d' ' -f1 | sort -u)
		msg=$(message "${files[@]}")
		;;
	esac

	if ! Y switch -q "$b"; then
		problem "git switch $b failed"
		continue
	fi
	for e in "${edits[@]}"; do
		read -r f ln from to sfx <<<"$e"
		sed -i "${ln}s/\"$from\"/\"$to\"/" "$YREPO/$RECIPE_DIR/$f"
	done
	if Y commit -q -m "$msg" -- "${files[@]/#/$RECIPE_DIR/}"; then
		echo "  ${GREEN}committed $(Y --no-pager log -1 --format='%h %s')${RESET}"
	else
		problem "$b: git commit failed, changes reverted"
		Y restore --staged --worktree -- "${files[@]/#/$RECIPE_DIR/}"
		left_out[$b]="git commit failed"
	fi
done
((problems > step_start)) && go_on "$((problems - step_start)) problem(s) in the recipes. Go on and push the Yocto branches?"

# ==== step 4: push the recipes ====================================================
echo
echo "${BOLD}==== Step 4: push the recipes${RESET}"
yname=yocto
for b in "${ybranches[@]}"; do
	echo "${BOLD}-- $b${RESET}"
	if [ -n "${left_out[$b]:-}" ]; then
		echo "left out: ${left_out[$b]}"
		result "$yname" "$b" "${RED}NOT PUSHED: ${left_out[$b]}${RESET}"
		continue
	fi
	if (($(count "$YREPO" "refs/remotes/origin/$b..refs/heads/$b") == 0)); then
		((DRY)) && what="no commit to push yet (without the changes of step 3)" || what="nothing to push"
		echo "$what"
		result "$yname" "$b" "$what"
		continue
	fi

	# every listed recipe must be there, and pin commits that are on origin
	why=""
	for f in ${recipes[$b]}; do
		read_recipe "$b" "$f"
		for e in "${R_ERR[@]}"; do why+="  $f: $e"$'\n'; done
		for ((i = 0; i < ${#R_LINE[@]}; i++)); do
			on_origin "$R_NAME" "${R_BRANCH[i]}" "${R_REV[i]}" ||
				why+="  $f: SRCREV${R_SFX[i]} ${R_REV[i]} is not on origin/${R_BRANCH[i]} of $R_NAME"$'\n'
		done
	done
	if [ -n "$why" ]; then
		if ((DRY)); then
			echo "${YELLOW}as things are now, not safe to push:"$'\n'"${why%$'\n'}${RESET}"
		else
			problem "push not safe:"$'\n'"${why%$'\n'}"
			result "$yname" "$b" "${RED}NOT PUSHED: not safe (see above)${RESET}"
			continue
		fi
	fi
	Y --no-pager diff --stat "refs/remotes/origin/$b..refs/heads/$b"
	push_branch "$YREPO" "$yname" "$b"
done

((problems)) && finish 1
finish 0

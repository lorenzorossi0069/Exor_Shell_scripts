#!/usr/bin/env bash
#
# pushAllRecipes.sh - push every Yocto BSP branch of file_listing_branches_and_recipes_for_YoctoBSP.md.
#
# Works in yocto-meta-exorint/recipes-kernel/linux. For each branch in the table (once per branch,
# even if it has several recipes): git switch, git pull --rebase, check with git status that a push
# is safe, show the commits to push, ask, git push.
#
# - The repo is checked before anything is switched: if it is not ready, nothing is done.
# - A conflicting rebase is aborted (git rebase --abort) and that branch is not pushed.
# - Every push is confirmed, and after each push, before the next git switch, the user is asked
#   whether to go on (-y: no questions). With -n nothing is switched, pulled or pushed.
# At the end (also on error or Ctrl-C) the repo is switched back to its original branch.
#
# Environment (for testing): YOCTO_LIST_MD, YOCTO_REPO override the default paths.

set -u

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIST_MD=${YOCTO_LIST_MD:-$script_dir/file_listing_branches_and_recipes_for_YoctoBSP.md}
REPO=${YOCTO_REPO:-$script_dir/yocto-meta-exorint}
RECIPE_DIR=recipes-kernel/linux

usage() {
	cat <<EOF
Usage: $(basename "$0") [-n] [-y] [-h]

In $(basename "$REPO")/$RECIPE_DIR, first check that the repo is ready (see below), then for each
branch in the table of $(basename "$LIST_MD"):
  1. git switch <branch>
  2. git pull --rebase           (a conflicting rebase is aborted and the branch is not pushed)
  3. check that a push is safe: git status clean, no operation in progress, not behind origin,
     every listed recipe present
  4. show the commits not yet on origin and the files they change
  5. ask, then git push
  6. after each push, before switching to the next branch, ask whether to go on (no = stop)
At the end the repo is switched back to its original branch.

Options:
  -n   dry run: only the initial check and, per branch, the commits ahead of origin
       as last fetched; no switch, no pull, no push
  -y   no questions: push, and go on after each push, without asking
  -h   show this help

Ready means: no staged or modified tracked files, no merge/rebase/cherry-pick/revert/bisect in
progress, no editor swap file (.*.sw?) in $RECIPE_DIR, and every listed branch exists locally
and tracks origin/<branch>.

Exit status: 0 every branch pushed or with nothing to push, 1 some branch not pushed (failed or
declined), 2 usage or setup error (nothing was done), 3 stopped by the user after a push.
EOF
}

DRY=0
YES=0
while getopts "nyh" opt; do
	case $opt in
	n) DRY=1 ;;
	y) YES=1 ;;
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

# ask "question" -> 0 for yes (always yes with -y); reads the answer from stdin
ask() {
	local a
	((YES)) && return 0
	read -r -p "$1 [y/N] " a || return 1
	[[ $a == [yY]* ]]
}

# ---- read the branch/recipe pairs (same table as update_yocto_srcrev.sh) ------
[ -f "$LIST_MD" ] || die "$LIST_MD not found"
mapfile -t PAIRS < <(sed -nE 's/^\|[[:space:]]*[0-9]+[[:space:]]*\|[[:space:]]*`([^`]+)`[[:space:]]*\|[[:space:]]*`([^`]+)`.*$/\1:\2/p' "$LIST_MD")
((${#PAIRS[@]})) || die "no branch/recipe pairs found in $LIST_MD"
declare -a branches=()
declare -A recipes=() # recipes[branch] = "r1 r2 ..."
for p in "${PAIRS[@]}"; do
	b=${p%%:*} f=${p#*:}
	[ -n "${recipes[$b]+x}" ] || branches+=("$b")
	recipes[$b]+="$f "
done

git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || die "'$REPO' is not a git repository"
REPO=$(git -C "$REPO" rev-parse --show-toplevel) || die "cannot find the top folder of the repo"
cd "$REPO/$RECIPE_DIR" || die "cannot cd to $REPO/$RECIPE_DIR"
# git from the repo root: the current folder could disappear while switching or rebasing
G() { git -C "$REPO" "$@"; }

in_progress() { # prints the operation in progress, if any
	local f
	for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer rebase-merge rebase-apply BISECT_LOG; do
		(cd "$REPO" && [ -e "$(git rev-parse --git-path "$f")" ]) && { echo "$f"; return 0; }
	done
	return 1
}

# not_clean -> prints why git status does not allow a push; nothing printed = clean
not_clean() {
	local st op
	st=$(G status --porcelain --untracked-files=no) || { echo "git status failed"; return; }
	[ -z "$st" ] || printf 'staged or modified tracked files not committed:\n%s\n' "$st"
	op=$(in_progress) && echo "operation in progress ($op: merge/rebase/cherry-pick/revert/bisect)"
	return 0
}

# ---- the repo must be ready, before anything is switched ----------------------
unsafe=0
notready() { echo "${RED}ERROR:${RESET} $*" >&2; unsafe=1; }

why=$(not_clean)
[ -z "$why" ] || notready "$(basename "$REPO"): $why"
swp=$(find "$REPO/$RECIPE_DIR" -maxdepth 1 -name '.*.sw?' -printf '%f ')
[ -z "$swp" ] || notready "editor swap file(s) in $RECIPE_DIR: $swp(is a recipe open in an editor?)"
for b in "${branches[@]}"; do
	if ! G rev-parse --verify --quiet "refs/heads/$b" >/dev/null; then
		notready "no local branch $b"
		continue
	fi
	up=$(G rev-parse --abbrev-ref "$b@{upstream}" 2>/dev/null) || up=none
	[ "$up" = "origin/$b" ] || notready "branch $b does not track origin/$b (upstream: $up)"
done
if ((unsafe)); then
	echo "Not ready: fix the above first. Nothing was switched, pulled or pushed." >&2
	exit 2
fi
echo "${GREEN}$(basename "$REPO") ready${RESET} (git status: nothing staged or modified, no operation in progress)"

orig_branch=$(G symbolic-ref --quiet --short HEAD || true)
orig_sha=$(G rev-parse HEAD)
restore() {
	((DRY)) && return
	if [ -n "$orig_branch" ]; then
		[ "$(G symbolic-ref --quiet --short HEAD || true)" = "$orig_branch" ] && return
		echo "Switching back to $orig_branch" >&2
		G switch -q "$orig_branch" || echo "WARNING: could not switch back to $orig_branch" >&2
	else
		[ "$(G rev-parse HEAD)" = "$orig_sha" ] && return
		echo "Switching back to detached ${orig_sha:0:10}" >&2
		G switch -q --detach "$orig_sha" || echo "WARNING: could not switch back to $orig_sha" >&2
	fi
}
trap restore EXIT
trap 'exit 130' INT TERM

# ---- each branch --------------------------------------------------------------
declare -a report=()
failed=0
result() { # branch text [fail]
	report+=("$(printf '%-28s %s' "$1" "$2")")
	[ "${3:-}" = fail ] && failed=$((failed + 1))
	return 0
}

stopped=0
for ((i = 0; i < ${#branches[@]}; i++)); do
	b=${branches[i]}
	up=origin/$b
	echo
	echo "${BOLD}==== $b${RESET}  (${recipes[$b]% })"

	if ((DRY)); then
		n=$(G rev-list --count "$up..$b")
		behind=$(G rev-list --count "$b..$up")
		G --no-pager log --oneline "$up..$b"
		result "$b" "dry run: $n commit(s) ahead of $up, $behind behind (as last fetched)"
		continue
	fi

	if ! G switch -q "$b"; then
		result "$b" "${RED}NOT PUSHED: git switch failed${RESET}" fail
		continue
	fi

	echo "git pull --rebase"
	if ! G pull --rebase; then
		case $(in_progress) in
		rebase-*)
			echo "Rebase stopped: aborting it, $b is left as before the pull" >&2
			G rebase --abort
			;;
		esac
		result "$b" "${RED}NOT PUSHED: git pull --rebase failed${RESET}" fail
		continue
	fi

	# is a push safe?
	G status --short --branch --untracked-files=no
	why=$(not_clean)
	behind=$(G rev-list --count "HEAD..$up")
	((behind == 0)) || why+="${why:+$'\n'}$behind commit(s) behind $up"
	for f in ${recipes[$b]}; do
		[ -f "$REPO/$RECIPE_DIR/$f" ] || why+="${why:+$'\n'}listed recipe $f not found"
	done
	if [ -n "$why" ]; then
		echo "${RED}Push not safe: $why${RESET}"
		result "$b" "${RED}NOT PUSHED: push not safe (see above)${RESET}" fail
		continue
	fi

	n=$(G rev-list --count "$up..HEAD")
	if ((n == 0)); then
		echo "${GREEN}nothing to push${RESET}"
		result "$b" "nothing to push"
		continue
	fi
	echo "$n commit(s) to push to $up:"
	G --no-pager log --oneline "$up..HEAD"
	G --no-pager diff --stat "$up..HEAD"

	if ! ask "Push $n commit(s) of $b to $up?"; then
		result "$b" "${YELLOW}NOT PUSHED: declined${RESET}" fail
		continue
	fi
	# explicit branch: independent of the user's push.default
	if G push origin "$b"; then
		result "$b" "${GREEN}pushed $n commit(s), now at $(G rev-parse --short=12 HEAD)${RESET}"
	else
		result "$b" "${RED}NOT PUSHED: git push failed${RESET}" fail
	fi

	# after each push, before the next git switch: ask whether to go on
	if ((i + 1 < ${#branches[@]})) &&
		! ask "Go on with the next branch (${branches[i + 1]})? (no = stop here)"; then
		echo "${YELLOW}Stopped by the user${RESET}"
		for ((j = i + 1; j < ${#branches[@]}; j++)); do
			result "${branches[j]}" "${YELLOW}NOT DONE: stopped before it${RESET}"
		done
		stopped=1
		break
	fi
done

echo
echo "${BOLD}Summary${RESET}"
printf '  %s\n' "${report[@]}"
((stopped)) && { echo "${YELLOW}Stopped by the user after a push${RESET}"; exit 3; }
((failed)) && { echo "${YELLOW}$failed branch(es) not pushed${RESET}"; exit 1; }
exit 0

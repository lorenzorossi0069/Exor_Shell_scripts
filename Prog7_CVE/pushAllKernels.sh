#!/usr/bin/env bash
#
# pushAllKernels.sh - push every kernel repo/branch pair of file_listing_repos_and_branches_for_Kernel.md.
#
# For each pair: check that the repo is ready (git status: nothing staged or modified in tracked
# files, no merge/rebase/cherry-pick/revert in progress), git switch to the branch,
# git pull --rebase, show the commits to push, ask, git push.
#
# - All repos are checked before anything is switched: if one is not ready, nothing is done.
# - A conflicting rebase is aborted (git rebase --abort) and that pair is not pushed.
# - After the pull, HEAD is compared with local_commit in commitChangesList.txt (if the pair is
#   listed there): if the rebase changed the commits, it warns that the file is out of date
#   (update_yocto_srcrev.sh would pin commits that are not on origin).
# - Every push is confirmed, and after each push, before the next git switch, the user is asked
#   whether to go on (-y: no questions). With -n nothing is switched, pulled or pushed.
# At the end (also on error or Ctrl-C) every repo is switched back to its original branch.
#
# Environment (for testing): CVE_LIST_MD = file with the repo/branch table,
# COMMIT_LIST = commit list to compare with (default: commitChangesList.txt next to this script).

set -u

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIST_MD=${CVE_LIST_MD:-$script_dir/file_listing_repos_and_branches_for_Kernel.md}
COMMIT_LIST=${COMMIT_LIST:-$script_dir/commitChangesList.txt}

usage() {
	cat <<EOF
Usage: $(basename "$0") [-n] [-y] [-h]

For each repo/branch pair in the table of $(basename "$LIST_MD") (repos next to this script):
  1. check that the repo is ready to push (no staged or modified tracked files,
     no merge/rebase/cherry-pick/revert in progress): all repos, before doing anything
  2. git switch <branch>
  3. git pull --rebase           (a conflicting rebase is aborted and the pair is not pushed)
  4. show the commits not yet on origin, and warn if HEAD differs from local_commit
     in $(basename "$COMMIT_LIST")
  5. ask, then git push
  6. after each push, before switching to the next pair, ask whether to go on (no = stop)
At the end every repo is switched back to its original branch.

Options:
  -n   dry run: only the checks of step 1 and, per pair, the commits ahead of origin
       as last fetched; no switch, no pull, no push
  -y   no questions: push, and go on after each push, without asking
  -h   show this help

Exit status: 0 every pair pushed or with nothing to push, 1 some pair not pushed (failed or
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

cd "$script_dir" || exit 2

if [ -t 1 ]; then
	RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
	RED='' GREEN='' YELLOW='' BOLD='' RESET=''
fi

# ask "question" -> 0 for yes (always yes with -y); reads the answer from stdin
ask() {
	local a
	((YES)) && return 0
	read -r -p "$1 [y/N] " a || return 1
	[[ $a == [yY]* ]]
}

# ---- read the repo/branch pairs (same table as check_cve_commits.sh) ----------
[ -f "$LIST_MD" ] || { echo "ERROR: $LIST_MD not found" >&2; exit 2; }
mapfile -t PAIRS < <(sed -nE 's/^\|[[:space:]]*[0-9]+[[:space:]]*\|[[:space:]]*`([^`]+)`[[:space:]]*\|[[:space:]]*`([^`]+)`.*$/\1:\2/p' "$LIST_MD")
((${#PAIRS[@]})) || { echo "ERROR: no repo/branch pairs found in $LIST_MD" >&2; exit 2; }

# local_commit of each pair in the commit list (if there is one): TO[repo|branch]
declare -A TO=()
if [ -f "$COMMIT_LIST" ]; then
	while IFS= read -r l; do
		[[ $l =~ ^([^#[:space:]][^[:space:]]*)[[:space:]]+([^[:space:]]+)[[:space:]]*=[[:space:]]*from[[:space:]]+[0-9a-f]{40}[[:space:]]+to[[:space:]]+([0-9a-f]{40}) ]] &&
			TO["${BASH_REMATCH[1]}|${BASH_REMATCH[2]}"]=${BASH_REMATCH[3]}
	done <"$COMMIT_LIST"
fi

# ---- step 1: every repo must be ready, before anything is switched -------------
declare -A orig_branch=() orig_sha=()
unsafe=0
for p in "${PAIRS[@]}"; do
	r=${p%%:*} b=${p#*:}
	if [ -z "${orig_sha[$r]:-}" ]; then
		if ! git -C "$r" rev-parse --git-dir >/dev/null 2>&1; then
			echo "${RED}ERROR:${RESET} '$r' is not a git repository" >&2
			exit 2
		fi
		orig_sha[$r]=$(git -C "$r" rev-parse HEAD)
		orig_branch[$r]=$(git -C "$r" symbolic-ref --quiet --short HEAD || true)
		if ! git -C "$r" diff --cached --quiet; then
			echo "${RED}ERROR:${RESET} $r has staged changes not committed" >&2
			unsafe=1
		fi
		if ! git -C "$r" diff --quiet; then
			echo "${RED}ERROR:${RESET} $r has modified tracked files not committed" >&2
			unsafe=1
		fi
		for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer rebase-merge rebase-apply BISECT_LOG; do
			if (cd "$r" && [ -e "$(git rev-parse --git-path "$f")" ]); then
				echo "${RED}ERROR:${RESET} $r has an operation in progress ($f: merge/rebase/cherry-pick/revert/bisect)" >&2
				unsafe=1
			fi
		done
	fi
	if ! git -C "$r" rev-parse --verify --quiet "refs/heads/$b" >/dev/null; then
		echo "${RED}ERROR:${RESET} $r has no local branch $b" >&2
		unsafe=1
	elif ! git -C "$r" rev-parse --verify --quiet "$b@{upstream}" >/dev/null; then
		echo "${RED}ERROR:${RESET} $r branch $b has no upstream (origin) branch" >&2
		unsafe=1
	fi
done
if ((unsafe)); then
	echo "Not ready: commit, stash or finish the operations first. Nothing was switched, pulled or pushed." >&2
	exit 2
fi
echo "${GREEN}All repos ready${RESET} (git status: nothing staged or modified, no operation in progress)"

restore() {
	((DRY)) && return
	local r cur
	for r in "${!orig_sha[@]}"; do
		if [ -n "${orig_branch[$r]}" ]; then
			cur=$(git -C "$r" symbolic-ref --quiet --short HEAD || true)
			[ "$cur" = "${orig_branch[$r]}" ] && continue
			echo "Switching $r back to ${orig_branch[$r]}" >&2
			git -C "$r" switch -q "${orig_branch[$r]}" ||
				echo "WARNING: could not switch $r back to ${orig_branch[$r]}" >&2
		else
			[ "$(git -C "$r" rev-parse HEAD)" = "${orig_sha[$r]}" ] && continue
			echo "Switching $r back to detached ${orig_sha[$r]:0:10}" >&2
			git -C "$r" switch -q --detach "${orig_sha[$r]}" ||
				echo "WARNING: could not switch $r back to ${orig_sha[$r]}" >&2
		fi
	done
}
trap restore EXIT
trap 'exit 130' INT TERM

# ---- steps 2-5 for each pair ------------------------------------------------
declare -a report=()
failed=0
result() { # repo branch text [fail]
	report+=("$(printf '%-12s %-28s %s' "$1" "$2" "$3")")
	[ "${4:-}" = fail ] && failed=$((failed + 1))
	return 0
}

stopped=0
for ((i = 0; i < ${#PAIRS[@]}; i++)); do
	p=${PAIRS[i]}
	r=${p%%:*} b=${p#*:}
	echo
	echo "${BOLD}==== $r  $b${RESET}"
	up=$(git -C "$r" rev-parse --abbrev-ref "$b@{upstream}")

	if ((DRY)); then
		n=$(git -C "$r" rev-list --count "$up..$b")
		behind=$(git -C "$r" rev-list --count "$b..$up")
		git -C "$r" --no-pager log --oneline "$up..$b"
		result "$r" "$b" "dry run: $n commit(s) ahead of $up, $behind behind (as last fetched)"
		continue
	fi

	if ! git -C "$r" switch -q "$b"; then
		result "$r" "$b" "${RED}NOT PUSHED: git switch failed${RESET}" fail
		continue
	fi

	echo "git pull --rebase"
	before=$(git -C "$r" rev-parse HEAD)
	if ! git -C "$r" pull --rebase; then
		if (cd "$r" && { [ -e "$(git rev-parse --git-path rebase-merge)" ] ||
			[ -e "$(git rev-parse --git-path rebase-apply)" ]; }); then
			echo "Rebase stopped: aborting it, $b is left as before the pull" >&2
			git -C "$r" rebase --abort
		fi
		result "$r" "$b" "${RED}NOT PUSHED: git pull --rebase failed${RESET}" fail
		continue
	fi
	head=$(git -C "$r" rev-parse HEAD)

	n=$(git -C "$r" rev-list --count "$up..HEAD")
	if ((n == 0)); then
		echo "${GREEN}nothing to push${RESET}"
		result "$r" "$b" "nothing to push"
		continue
	fi
	echo "$n commit(s) to push to $up:"
	git -C "$r" --no-pager log --oneline "$up..HEAD"

	# commitChangesList.txt still right? (the rebase gives new hashes if origin had moved)
	k="$r|$b"
	if [ -n "${TO[$k]+x}" ] && [ "${TO[$k]}" != "$head" ]; then
		echo "${YELLOW}WARNING: HEAD $head differs from local_commit ${TO[$k]} in $(basename "$COMMIT_LIST")${RESET}"
		[ "$before" != "$head" ] && echo "${YELLOW}         (git pull --rebase changed the commits: origin had moved)${RESET}"
		echo "${YELLOW}         Run commitChangesList.sh again before update_yocto_srcrev.sh${RESET}"
	fi

	if ! ask "Push $n commit(s) of $r $b to $up?"; then
		result "$r" "$b" "${YELLOW}NOT PUSHED: declined${RESET}" fail
		continue
	fi
	if git -C "$r" push; then
		result "$r" "$b" "${GREEN}pushed $n commit(s), now at ${head:0:12}${RESET}"
	else
		result "$r" "$b" "${RED}NOT PUSHED: git push failed${RESET}" fail
	fi

	# after each push, before the next git switch: ask whether to go on
	if ((i + 1 < ${#PAIRS[@]})); then
		next=${PAIRS[i + 1]}
		if ! ask "Go on with the next pair (${next%%:*} ${next#*:})? (no = stop here)"; then
			echo "${YELLOW}Stopped by the user${RESET}"
			for ((j = i + 1; j < ${#PAIRS[@]}; j++)); do
				result "${PAIRS[j]%%:*}" "${PAIRS[j]#*:}" "${YELLOW}NOT DONE: stopped before it${RESET}"
			done
			stopped=1
			break
		fi
	fi
done

echo
echo "${BOLD}Summary${RESET}"
printf '  %s\n' "${report[@]}"
((stopped)) && { echo "${YELLOW}Stopped by the user after a push${RESET}"; exit 3; }
((failed)) && { echo "${YELLOW}$failed pair(s) not pushed${RESET}"; exit 1; }
exit 0

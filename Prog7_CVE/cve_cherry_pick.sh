#!/usr/bin/env bash
#
# cve_cherry_pick.sh - cherry-pick a CVE commit from one repo/branch to other repos/branches.
#
# Interactive. Asks for:
#   1. source repo and branch   (default: the repo you are in, and its current branch)
#   2. commit to cherry-pick    (default: the last commit of the source branch)
#   3. target(s): one of the known repo/branch pairs from file_listing_repos_and_branches_for_Kernel.md,
#      all of them, or another branch of one of those repos (chosen from "git branch")
# Source and target repos can only be those listed in that file.
# Then, for each target:
#   - git switch to the target branch (refused if the repo has uncommitted changes to
#     tracked files or a merge/rebase/cherry-pick in progress)
#   - if the target is a different repo: git fetch the remote that points to the source repo
#     (e.g. virtLKE -> ../lke/); if there is none, it offers to add one
#   - if the target branch already has a commit whose subject starts with the same
#     "BSP-xxxxx CVE-yyyy-zzzzz", it stops: "commit already found in target repo!"
#   - otherwise git cherry-pick <commit>, then git log --oneline -1 to show the new commit
# The target repos are left on the target branch, so the result can be inspected.
#
# Environment (for testing): CVE_WS = workspace folder (default: this script's folder),
# CVE_LIST_MD = file with the repo/branch table (default: $CVE_WS/file_listing_repos_and_branches_for_Kernel.md).

set -u

WS=${CVE_WS:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
LIST_MD=${CVE_LIST_MD:-$WS/file_listing_repos_and_branches_for_Kernel.md}
PREFIX_RE='^BSP-[0-9]+ CVE-[0-9]{4}-[0-9]+'

if [ -t 1 ]; then
	BOLD=$'\e[1m' RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' RESET=$'\e[0m'
else
	BOLD="" RED="" GREEN="" YELLOW="" RESET=""
fi

case ${1:-} in
-h | --help)
	sed -n '3,23p' "$0" | sed 's/^# \{0,1\}//'
	exit 0
	;;
esac

die() {
	echo "${RED}ERROR:${RESET} $*" >&2
	exit 2
}

# ask <prompt> <default>: read an answer into REPLY (the default if the answer is empty)
ask() {
	local a
	if [ -n "$2" ]; then
		read -rp "$1 [$2]: " a || die "no input"
	else
		read -rp "$1: " a || die "no input"
	fi
	REPLY=${a:-$2}
}

# resolve_repo <name or path>: print the repo's top-level folder (a bare name is looked up
# first from the current folder, then in the workspace)
resolve_repo() {
	local p=$1
	[ -d "$p" ] || p="$WS/$1"
	git -C "$p" rev-parse --show-toplevel 2>/dev/null
}

# resolve_listed_repo <name or path>: like resolve_repo, but only for the repos in the table
resolve_listed_repo() {
	local top id n
	top=$(resolve_repo "$1") || return 1
	id=$(real_path "$top")
	for n in "${REPOS[@]}"; do
		[ "$(real_path "$WS/$n")" = "$id" ] && { echo "$top"; return 0; }
	done
	return 1
}

is_branch() { git -C "$1" show-ref --verify --quiet "refs/heads/$2"; }

real_path() { (cd "$1" 2>/dev/null && pwd -P); }

# busy <repo>: true (and prints why) if the repo is not safe to switch
busy() {
	local r=$1 f
	if ! git -C "$r" diff --quiet HEAD --; then
		echo "${RED}ERROR:${RESET} $(basename "$r") has uncommitted changes to tracked files"
		return 0
	fi
	for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer rebase-merge rebase-apply; do
		# --git-path is relative to the repo, so test it from inside the repo
		if (cd "$r" && [ -e "$(git rev-parse --git-path "$f")" ]); then
			echo "${RED}ERROR:${RESET} $(basename "$r") has a merge/rebase/cherry-pick in progress ($f)"
			return 0
		fi
	done
	return 1
}

# ---- known repo/branch pairs -------------------------------------------------
[ -f "$LIST_MD" ] || die "list of repos/branches not found: $LIST_MD"
mapfile -t PAIRS < <(sed -nE 's/^\|[[:space:]]*[0-9]+[[:space:]]*\|[[:space:]]*`([^`]+)`[[:space:]]*\|[[:space:]]*`([^`]+)`.*$/\1:\2/p' "$LIST_MD")
((${#PAIRS[@]})) || die "no repo/branch pairs found in the table of $LIST_MD"
# the repos of those pairs, without duplicates
mapfile -t REPOS < <(printf '%s\n' "${PAIRS[@]%%:*}" | awk '!seen[$0]++')

# ---- 1. source repo and branch ----------------------------------------------
echo "${BOLD}Source${RESET}"
echo "Repos (from $(basename "$LIST_MD")): ${REPOS[*]}"
# the current repo is the default only if it is a listed one
def_repo=$(resolve_listed_repo "$PWD" || true)
[[ -n $def_repo && $def_repo == "$WS"/* ]] && def_repo=${def_repo#"$WS"/}
ask "Source repo (name or path)" "$def_repo"
[ -n "$REPLY" ] || die "no source repo given (and the current folder is not in a listed repo)"
src_repo=$(resolve_listed_repo "$REPLY") || die "'$REPLY' is not one of the listed repos: ${REPOS[*]}"
src_name=$(basename "$src_repo")
src_id=$(real_path "$src_repo")

echo "Local branches in $src_name:"
git -C "$src_repo" branch | sed 's/^/  /'
ask "Source branch" "$(git -C "$src_repo" symbolic-ref --quiet --short HEAD || true)"
src_branch=$REPLY
[ -n "$src_branch" ] || die "no source branch given"
is_branch "$src_repo" "$src_branch" || die "branch '$src_branch' not found in $src_name"

# ---- 2. commit --------------------------------------------------------------
echo
echo "Last commits on $src_name:$src_branch:"
git -C "$src_repo" log -5 --format='  %h %s' "$src_branch" | cut -c1-120
ask "Commit ID to cherry-pick" "$(git -C "$src_repo" rev-parse --short "$src_branch")"
sha=$(git -C "$src_repo" rev-parse --verify --quiet "$REPLY^{commit}") ||
	die "commit '$REPLY' not found in $src_name"
subject=$(git -C "$src_repo" log -1 --format=%s "$sha")
prefix=$(grep -oE "$PREFIX_RE" <<<"$subject") ||
	die "the subject does not start with 'BSP-xxxxx CVE-yyyy-zzzzz': $subject"
[ "$(git -C "$src_repo" rev-list --parents -n1 "$sha" | wc -w)" -le 2 ] ||
	die "${sha:0:10} is a merge commit; cherry-pick it by hand with -m"
git -C "$src_repo" merge-base --is-ancestor "$sha" "$src_branch" ||
	echo "${YELLOW}WARNING:${RESET} ${sha:0:10} is not on $src_name:$src_branch"

# ---- 3. target(s) -----------------------------------------------------------
echo
echo "${BOLD}Target${RESET}"
cands=()
for p in "${PAIRS[@]}"; do
	r=$(resolve_repo "${p%%:*}" || true)
	[ -n "$r" ] && [ "$(real_path "$r")" = "$src_id" ] && [ "${p#*:}" = "$src_branch" ] && continue
	cands+=("$p")
done
echo "Known repo/branch pairs (from $(basename "$LIST_MD")):"
for i in "${!cands[@]}"; do printf '  %d) %s\n' $((i + 1)) "${cands[i]}"; done
echo "  a) all of the above"
echo "  o) other branch of a listed repo"
targets=()
while ((${#targets[@]} == 0)); do
	ask "Choose target" ""
	case $REPLY in
	a | A) targets=("${cands[@]}") ;;
	o | O)
		ask "Target repo (${REPOS[*]})" ""
		tr=$(resolve_listed_repo "$REPLY") || { echo "'$REPLY' is not one of the listed repos: ${REPOS[*]}"; continue; }
		echo "Local branches in $(basename "$tr"):"
		git -C "$tr" branch | sed 's/^/  /'
		ask "Target branch" "$(git -C "$tr" symbolic-ref --quiet --short HEAD || true)"
		is_branch "$tr" "$REPLY" || { echo "branch '$REPLY' not found"; continue; }
		targets=("$tr:$REPLY")
		;;
	*)
		if [[ $REPLY =~ ^[0-9]+$ ]] && ((REPLY >= 1 && REPLY <= ${#cands[@]})); then
			targets=("${cands[REPLY - 1]}")
		else
			echo "Invalid choice: '$REPLY'"
		fi
		;;
	esac
done

echo
echo "Cherry-pick ${BOLD}${sha:0:10} $subject${RESET}"
echo "from $src_name:$src_branch to:"
for t in "${targets[@]}"; do echo "  $(basename "${t%%:*}"):${t#*:}"; done
ask "Proceed? (y/N)" "N"
[[ $REPLY =~ ^[yY] ]] || { echo "Aborted, nothing changed."; exit 0; }

# ---- per-target work --------------------------------------------------------
# find_remote <target repo>: print the name of a remote that points to the source repo
find_remote() {
	local t=$1 name url kind dir
	while read -r name url kind; do
		[ "$kind" = "(fetch)" ] || continue
		dir=$(cd "$t" 2>/dev/null && cd "$url" 2>/dev/null && pwd -P) || continue
		[ "$dir" = "$src_id" ] && { echo "$name"; return 0; }
	done < <(git -C "$t" remote -v)
	return 1
}

# pick_one <target repo> <target branch>
# returns 0 picked, 3 already there, 1 cherry-pick failed (left in progress), 2 other error
pick_one() {
	local tr=$1 tb=$2 tn cur remote sug url found out
	tn=$(basename "$tr")
	echo
	echo "${BOLD}==> $tn:$tb${RESET}"
	is_branch "$tr" "$tb" || { echo "${RED}ERROR:${RESET} branch '$tb' not found in $tn"; return 2; }
	busy "$tr" && return 2

	cur=$(git -C "$tr" symbolic-ref --quiet --short HEAD || true)
	if [ "$cur" != "$tb" ]; then
		echo "git switch $tb"
		git -C "$tr" switch -q "$tb" || { echo "${RED}ERROR:${RESET} git switch failed"; return 2; }
	fi

	if [ "$(real_path "$tr")" != "$src_id" ]; then
		if ! remote=$(find_remote "$tr"); then
			case $src_name in
			lke) sug=virtLKE ;;
			imx6linux) sug=virtIMX ;;
			stm32_linux) sug=virtSTM32 ;;
			*) sug="virt${src_name^^}" ;;
			esac
			if [ "$(dirname "$(real_path "$tr")")" = "$(dirname "$src_id")" ]; then
				url="../$src_name/"
			else
				url=$src_id
			fi
			echo "$tn has no remote pointing to $src_name."
			ask "Add it with 'git remote add $sug $url'? (y/N)" "N"
			[[ $REPLY =~ ^[yY] ]] || { echo "Skipped $tn:$tb (no remote for $src_name)"; return 2; }
			git -C "$tr" remote add "$sug" "$url" || return 2
			remote=$sug
		fi
		echo "git fetch $remote"
		git -C "$tr" fetch -q "$remote" || { echo "${RED}ERROR:${RESET} git fetch $remote failed"; return 2; }
		git -C "$tr" cat-file -e "$sha^{commit}" 2>/dev/null ||
			{ echo "${RED}ERROR:${RESET} ${sha:0:10} not found after fetching $remote"; return 2; }
	fi

	found=$(git -C "$tr" log --format='%h %s' -F --grep="$prefix" "$tb" |
		grep -E "^[0-9a-f]+ $prefix( |\$)" | head -n1)
	if [ -n "$found" ]; then
		echo "${YELLOW}commit already found in target repo!${RESET}"
		echo "  $found"
		return 3
	fi

	echo "git cherry-pick ${sha:0:10}"
	# keep git's output only if the cherry-pick fails (it then explains the conflicts)
	if ! out=$(git -C "$tr" cherry-pick "$sha" 2>&1); then
		echo "$out"
		echo "${RED}cherry-pick failed${RESET} in $tn:$tb."
		echo "Resolve it there, then 'git cherry-pick --continue' (or 'git cherry-pick --abort')."
		return 1
	fi
	git -C "$tr" --no-pager log --oneline -1
	return 0
}

picked=() already=() errors=()
for t in "${targets[@]}"; do
	tr=$(resolve_repo "${t%%:*}") || { echo "${RED}ERROR:${RESET} repo '${t%%:*}' not found"; errors+=("$t"); continue; }
	label="$(basename "$tr"):${t#*:}"
	pick_one "$tr" "${t#*:}"
	case $? in
	0) picked+=("$label") ;;
	3) already+=("$label") ;;
	1) errors+=("$label (cherry-pick in progress)"); break ;;
	*) errors+=("$label") ;;
	esac
done

if ((${#targets[@]} > 1)); then
	echo
	echo "${BOLD}Summary for ${sha:0:10} $prefix${RESET}"
	for l in "${picked[@]}"; do echo "  ${GREEN}picked${RESET}   $l"; done
	for l in "${already[@]}"; do echo "  ${YELLOW}already${RESET}  $l"; done
	for l in "${errors[@]}"; do echo "  ${RED}error${RESET}    $l"; done
fi

((${#errors[@]} == 0 && ${#already[@]} == 0))

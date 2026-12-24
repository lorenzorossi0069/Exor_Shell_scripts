#!/usr/bin/env bash
#
# cve_cherry_pick_xxx.sh - like cve_cherry_pick.sh, for a source commit whose subject starts
# with "xxx-<id> CVE-<yyyy>-<nnnnn>" instead of "BSP-<id> CVE-...". Each cherry-picked commit
# is amended to "BSP-<id> CVE-...", and at the end the source commit is amended the same way.
#
# Interactive. Asks for:
#   1. source repo and branch   (default: the repo you are in, and its current branch); the
#      repo must be one of those listed in file_listing_repos_and_branches_for_Kernel.md
#   2. commit to cherry-pick    (default: the last commit of the source branch); its subject
#      must start with "xxx-<id> CVE-<yyyy>-<nnnnn>" (exactly three lowercase "x")
#   3. target(s): one of the repo/branch pairs listed in file_listing_repos_and_branches_for_Kernel.md, or all
#      of them. Only those pairs can be targets: cherry-pick and amend are never offered for
#      any other repo/branch.
# Then, for each target:
#   - if the target branch already has a commit starting with "BSP-<id> CVE-..." or
#     "xxx-<id> CVE-..." (same ids), it stops there: "commit already found in target repo!"
#   - asks for confirmation once (showing the commit one-line and the new subject), then:
#     git switch to the target branch, git fetch the remote pointing to the source repo
#     (if a different repo), git cherry-pick, and git commit --amend to replace "xxx-" with
#     "BSP-" at the start of the subject (the rest of the message is unchanged)
#   - shows git log --oneline -1
# Finally it asks for confirmation and amends the source commit the same way. This is only
# done when the source repo/branch is listed in file_listing_repos_and_branches_for_Kernel.md and the commit is
# the last one of the source branch (otherwise it would need a rebase, which this script does
# not do).
# A repo is not touched if it has uncommitted changes to tracked files or a
# merge/rebase/cherry-pick in progress. At the end (also on error or Ctrl-C) every repo
# the script switched is switched back to the branch it was on at the start, except a repo
# left with a failed cherry-pick to resolve.
#
# Environment (for testing): CVE_WS = workspace folder (default: this script's folder),
# CVE_LIST_MD = file with the repo/branch table (default: $CVE_WS/file_listing_repos_and_branches_for_Kernel.md).

set -u

WS=${CVE_WS:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
LIST_MD=${CVE_LIST_MD:-$WS/file_listing_repos_and_branches_for_Kernel.md}
XXX_RE='^xxx-([0-9]+) (CVE-[0-9]{4}-[0-9]+)'

if [ -t 1 ]; then
	BOLD=$'\e[1m' RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' RESET=$'\e[0m'
else
	BOLD="" RED="" GREEN="" YELLOW="" RESET=""
fi

case ${1:-} in
-h | --help)
	awk 'NR > 2 && /^#/ { sub(/^# ?/, ""); print; next } NR > 2 { exit }' "$0"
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

# confirm <question> <line>...: show the lines (commit one-lines), then ask y/N
confirm() {
	local q=$1 l
	shift
	for l in "$@"; do echo "    $l"; done
	ask "$q (y/N)" "N"
	[[ $REPLY =~ ^[yY] ]]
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

# busy <repo>: true (and prints why) if the repo is not safe to switch or commit in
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

# Branch (or, if detached, commit) each repo was on before the script first switched it.
declare -A ORIG_BRANCH=() ORIG_SHA=()

# switch_to <repo> <branch>: git switch if not already there (remembering where the repo was)
switch_to() {
	local cur
	cur=$(git -C "$1" symbolic-ref --quiet --short HEAD || true)
	[ "$cur" = "$2" ] && return 0
	if [ -z "${ORIG_SHA[$1]:-}" ]; then
		ORIG_SHA[$1]=$(git -C "$1" rev-parse HEAD)
		ORIG_BRANCH[$1]=$cur
	fi
	echo "git switch $2"
	git -C "$1" switch -q "$2" || { echo "${RED}ERROR:${RESET} git switch failed"; return 1; }
}

# restore: switch every repo switched by switch_to back to where it was at the start.
# A busy repo (e.g. a failed cherry-pick to resolve) is left where it is, with a warning.
RESTORED=0
restore() {
	local r back why
	((RESTORED)) && return 0
	RESTORED=1
	((${#ORIG_SHA[@]})) || return 0
	echo
	echo "${BOLD}==> switching back to the initial branches${RESET}"
	for r in "${!ORIG_SHA[@]}"; do
		back=${ORIG_BRANCH[$r]:-${ORIG_SHA[$r]:0:10} (detached)}
		if why=$(busy "$r"); then
			echo "${YELLOW}WARNING:${RESET} $(basename "$r") left on $(git -C "$r" symbolic-ref --quiet --short HEAD || echo detached HEAD), not switched back to $back:"
			echo "  $why"
			continue
		fi
		echo "$(basename "$r"): git switch $back"
		if [ -n "${ORIG_BRANCH[$r]}" ]; then
			git -C "$r" switch -q "${ORIG_BRANCH[$r]}"
		else
			git -C "$r" switch -q --detach "${ORIG_SHA[$r]}"
		fi || echo "${RED}ERROR:${RESET} could not switch $(basename "$r") back to $back"
	done
}
trap restore EXIT
trap 'exit 130' INT TERM

# amend_head <repo>: replace "xxx-" with "BSP-" at the start of HEAD's subject; the rest of
# the message is kept byte for byte (raw message from cat-file, committed verbatim)
amend_head() {
	local r=$1 msg rc
	msg=$(mktemp)
	git -C "$r" cat-file commit HEAD | sed '1,/^$/d' | sed '1s/^xxx-/BSP-/' >"$msg"
	git -C "$r" commit -q --amend --cleanup=verbatim -F "$msg"
	rc=$?
	rm -f "$msg"
	return $rc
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
[[ $subject =~ $XXX_RE ]] ||
	die "the subject does not start with 'xxx-<id> CVE-<yyyy>-<nnnnn>': $subject"
num=${BASH_REMATCH[1]}
cve=${BASH_REMATCH[2]}
new_subject="BSP-${subject#xxx-}"
src_line=$(git -C "$src_repo" log -1 --format='%h %s' "$sha")
[ "$(git -C "$src_repo" rev-list --parents -n1 "$sha" | wc -w)" -le 2 ] ||
	die "${sha:0:10} is a merge commit; cherry-pick it by hand with -m"
git -C "$src_repo" merge-base --is-ancestor "$sha" "$src_branch" ||
	echo "${YELLOW}WARNING:${RESET} ${sha:0:10} is not on $src_name:$src_branch"

# ---- 3. target(s) -----------------------------------------------------------
# Only the pairs listed in $LIST_MD can be targets (minus the source pair itself).
echo
echo "${BOLD}Target${RESET}"
cands=()
src_listed=0 # is the source repo/branch one of the listed pairs?
for p in "${PAIRS[@]}"; do
	r=$(resolve_repo "${p%%:*}" || true)
	if [ -n "$r" ] && [ "$(real_path "$r")" = "$src_id" ] && [ "${p#*:}" = "$src_branch" ]; then
		src_listed=1
		continue
	fi
	cands+=("$p")
done
((${#cands[@]})) || die "no target: $(basename "$LIST_MD") lists no repo/branch other than the source"
echo "Repo/branch pairs listed in $(basename "$LIST_MD"):"
for i in "${!cands[@]}"; do printf '  %d) %s\n' $((i + 1)) "${cands[i]}"; done
echo "  a) all of the above"
targets=()
while ((${#targets[@]} == 0)); do
	ask "Choose target" ""
	case $REPLY in
	a | A) targets=("${cands[@]}") ;;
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
echo "Plan (each target, and the source amend, is confirmed separately):"
echo "  commit: $src_line"
echo "  new subject: $new_subject"
for t in "${targets[@]}"; do echo "  cherry-pick + amend into $(basename "${t%%:*}"):${t#*:}"; done
if ((src_listed)); then
	echo "  then amend the source commit on $src_name:$src_branch"
else
	echo "  the source commit on $src_name:$src_branch is not amended (not listed in $(basename "$LIST_MD"))"
fi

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
# returns 0 picked and amended, 3 already there, 4 skipped by the user,
#         1 cherry-pick failed (left in progress), 5 picked but the amend failed, 2 other error
pick_one() {
	local tr=$1 tb=$2 tn remote="" sug url found out steps
	tn=$(basename "$tr")
	echo
	echo "${BOLD}==> $tn:$tb${RESET}"
	is_branch "$tr" "$tb" || { echo "${RED}ERROR:${RESET} branch '$tb' not found in $tn"; return 2; }

	found=$(git -C "$tr" log --format='%h %s' -F --grep="$num $cve" "$tb" |
		grep -E "^[0-9a-f]+ (BSP|xxx)-$num $cve( |\$)" | head -n1)
	if [ -n "$found" ]; then
		echo "${YELLOW}commit already found in target repo!${RESET}"
		echo "  $found"
		return 3
	fi
	busy "$tr" && return 2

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
	fi

	steps="git switch $tb"
	[ -n "$remote" ] && steps+=", git fetch $remote"
	steps+=", git cherry-pick ${sha:0:10}, git commit --amend (xxx- -> BSP-)"
	echo "Steps: $steps"
	confirm "Cherry-pick and amend this commit into $tn:$tb?" "$src_line" "-> $new_subject" ||
		{ echo "Skipped $tn:$tb."; return 4; }

	switch_to "$tr" "$tb" || return 2
	if [ -n "$remote" ]; then
		echo "git fetch $remote"
		git -C "$tr" fetch -q "$remote" || { echo "${RED}ERROR:${RESET} git fetch $remote failed"; return 2; }
		git -C "$tr" cat-file -e "$sha^{commit}" 2>/dev/null ||
			{ echo "${RED}ERROR:${RESET} ${sha:0:10} not found after fetching $remote"; return 2; }
	fi

	echo "git cherry-pick ${sha:0:10}"
	# keep git's output only if the cherry-pick fails (it then explains the conflicts)
	if ! out=$(git -C "$tr" cherry-pick "$sha" 2>&1); then
		echo "$out"
		echo "${RED}cherry-pick failed${RESET} in $tn:$tb."
		echo "Resolve it there, then 'git cherry-pick --continue' (or 'git cherry-pick --abort')."
		return 1
	fi

	echo "git commit --amend"
	if ! amend_head "$tr"; then
		echo "${RED}ERROR:${RESET} git commit --amend failed; the commit was picked but keeps the xxx- subject"
		return 5
	fi
	git -C "$tr" --no-pager log --oneline -1
	return 0
}

picked=() already=() skipped=() errors=()
for t in "${targets[@]}"; do
	tr=$(resolve_repo "${t%%:*}") || { echo "${RED}ERROR:${RESET} repo '${t%%:*}' not found"; errors+=("$t"); continue; }
	label="$(basename "$tr"):${t#*:}"
	pick_one "$tr" "${t#*:}"
	case $? in
	0) picked+=("$label") ;;
	5) errors+=("$label (picked, amend failed)") ;;
	3) already+=("$label") ;;
	4) skipped+=("$label") ;;
	1) errors+=("$label (cherry-pick in progress)"); break ;;
	*) errors+=("$label") ;;
	esac
done

# ---- amend the source commit ------------------------------------------------
echo
echo "${BOLD}==> source $src_name:$src_branch${RESET}"
src_status=""
if ! ((src_listed)); then
	echo "${YELLOW}Not amended:${RESET} $src_name:$src_branch is not listed in $(basename "$LIST_MD")."
	src_status="not amended (not listed in $(basename "$LIST_MD"))"
elif [ "$(git -C "$src_repo" rev-parse "$src_branch")" != "$sha" ]; then
	echo "${YELLOW}Not amended:${RESET} ${sha:0:10} is not the last commit of $src_branch;"
	echo "amending it would need a rebase (history rewrite), which this script does not do."
	src_status="not amended (not the last commit of the branch)"
elif busy "$src_repo"; then
	src_status="error (repo busy)"
else
	pushed=$(git -C "$src_repo" branch -r --contains "$sha" --list 'origin/*' | tr -d ' ' | tr '\n' ' ')
	[ "$(git -C "$src_repo" symbolic-ref --quiet --short HEAD || true)" != "$src_branch" ] &&
		echo "Steps: git switch $src_branch, git commit --amend"
	ok=0
	if [ -n "$pushed" ]; then
		echo "${RED}WARNING:${RESET} this commit is already on $pushed"
		echo "Amending it rewrites a pushed commit; the branch would then need a force push."
		for l in "$src_line" "-> $new_subject"; do echo "    $l"; done
		ask "Type 'yes' to amend it anyway" ""
		[ "$REPLY" = yes ] && ok=1
	elif confirm "Amend the source commit (xxx- -> BSP-)?" "$src_line" "-> $new_subject"; then
		ok=1
	fi
	if ((ok)); then
		if switch_to "$src_repo" "$src_branch" && echo "git commit --amend" && amend_head "$src_repo"; then
			git -C "$src_repo" --no-pager log --oneline -1
			src_status="amended"
		else
			echo "${RED}ERROR:${RESET} could not amend the source commit"
			src_status="error"
		fi
	else
		echo "${YELLOW}Not amended:${RESET} the source commit keeps the xxx- subject."
		src_status="not amended (declined)"
	fi
fi

restore

# ---- summary ----------------------------------------------------------------
echo
echo "${BOLD}Summary for $new_subject${RESET}"
for l in "${picked[@]}"; do echo "  ${GREEN}picked${RESET}   $l"; done
for l in "${already[@]}"; do echo "  ${YELLOW}already${RESET}  $l"; done
for l in "${skipped[@]}"; do echo "  ${YELLOW}skipped${RESET}  $l"; done
for l in "${errors[@]}"; do echo "  ${RED}error${RESET}    $l"; done
echo "  source   $src_name:$src_branch: $src_status"

((${#errors[@]} == 0 && ${#already[@]} == 0 && ${#skipped[@]} == 0)) && [ "$src_status" = amended ]

#!/usr/bin/env bash
#
# check_cve_commits.sh - check that the last N commits match across the kernel trees/branches.
#
# By default it reads each branch with "git log <branch>" without switching.
# With -S it first switches each repo to the requested branch (git switch), and at the
# end switches every repo back to the branch it was on.
# It never commits, resets or rewrites anything.
#
# Environment (for testing): CVE_LIST_MD = file with the repo/branch table
# (default: file_listing_repos_and_branches_for_Kernel.md next to this script).

set -u

usage() {
	cat <<EOF
Usage: $(basename "$0") [-n N] [-d DEPTH] [-S] [-H] [REPO[:BRANCH]...]

Compare the last N commits of each REPO:BRANCH pair and report:
  0. a table of the commits side by side ("*" before "BSP-x CVE-y" = the text does not
     start with "mark affected code", i.e. a real fix)
  1. subjects not in the form "BSP-<id> CVE-<yyyy>-<nnnnn> <text>"
  2. commits missing from the last N of some pair (and where they are, if anywhere)
  3. commits whose full message (subject + body) differs between pairs
  4. common commits that appear in a different order

Commits are matched by their CVE id.

Options:
  -n N       number of commits to check (asked interactively if omitted)
  -d DEPTH   how far back in the branch to look for missing commits (default: 300)
  -S         git switch to each branch before reading it
             (default: read with "git log <branch>", no switch)
  -H         check only the checked-out branch (HEAD) of lke, imx6linux, stm32_linux
  -h         show this help

Without REPO arguments, the pairs listed in the table of $(basename "$LIST_MD")
(repos next to this script) are checked, in order:
$(if ((${#DEFAULT_TARGETS[@]})); then for t in "${DEFAULT_TARGETS[@]}"; do echo "  $t"; done; else echo "  (none: no pairs found in $LIST_MD)"; fi)
A REPO given without ":BRANCH" uses its checked-out branch (HEAD).

With -S, before switching, every repo must have no uncommitted changes to tracked files and no
merge/rebase/cherry-pick in progress; otherwise nothing is switched and it exits with 2.
At the end (also on error or Ctrl-C) each repo is switched back to its original branch.

Exit status: 0 all consistent, 1 differences found, 2 usage or repository error.
EOF
}

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Repo:branch pairs checked by default (repo paths relative to this script), read from the
# table in the shared list file, the same one read by cve_cherry_pick.sh and cve_cherry_pick_xxx.sh.
LIST_MD=${CVE_LIST_MD:-$script_dir/file_listing_repos_and_branches_for_Kernel.md}
DEFAULT_TARGETS=()
if [ -f "$LIST_MD" ]; then
	mapfile -t DEFAULT_TARGETS < <(sed -nE 's/^\|[[:space:]]*[0-9]+[[:space:]]*\|[[:space:]]*`([^`]+)`[[:space:]]*\|[[:space:]]*`([^`]+)`.*$/\1:\2/p' "$LIST_MD")
fi

N=""
DEPTH=300
SWITCH=0
USE_HEAD=0
while getopts "n:d:SHh" opt; do
	case $opt in
	n) N=$OPTARG ;;
	d) DEPTH=$OPTARG ;;
	S) SWITCH=1 ;;
	H) USE_HEAD=1 ;;
	h) usage; exit 0 ;;
	*) usage >&2; exit 2 ;;
	esac
done
shift $((OPTIND - 1))

if [ $# -gt 0 ]; then
	specs=("$@")
elif ((USE_HEAD)); then
	specs=("$script_dir/lke" "$script_dir/imx6linux" "$script_dir/stm32_linux")
else
	if ! ((${#DEFAULT_TARGETS[@]})); then
		echo "ERROR: no repo/branch pairs found in the table of $LIST_MD" >&2
		exit 2
	fi
	specs=()
	for t in "${DEFAULT_TARGETS[@]}"; do specs+=("$script_dir/$t"); done
fi

if [ -z "$N" ]; then
	read -rp "How many commits (N) to check? " N
fi
if ! [[ $N =~ ^[1-9][0-9]*$ ]]; then
	echo "ERROR: N must be a positive integer (got '$N')" >&2
	exit 2
fi
if ! [[ $DEPTH =~ ^[1-9][0-9]*$ ]]; then
	echo "ERROR: DEPTH must be a positive integer (got '$DEPTH')" >&2
	exit 2
fi

if [ -t 1 ]; then
	RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
	RED="" GREEN="" YELLOW="" BOLD="" RESET=""
fi

# ---- parse and validate the targets -----------------------------------------
repos=()  # repo path of target i
refs=()   # branch of target i ("HEAD" = whatever is checked out)
names=()  # display name of target i
for s in "${specs[@]}"; do
	if [[ $s == *:* ]]; then
		r=${s%%:*}
		ref=${s#*:}
	else
		r=$s
		ref=HEAD
	fi
	if ! git -C "$r" rev-parse --git-dir >/dev/null 2>&1; then
		echo "ERROR: '$r' is not a git repository" >&2
		exit 2
	fi
	r=$(cd "$r" && pwd)
	if ! git -C "$r" rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
		echo "ERROR: branch '$ref' not found in '$r'" >&2
		exit 2
	fi
	if [ "$ref" != HEAD ] && ! git -C "$r" show-ref --verify --quiet "refs/heads/$ref"; then
		echo "ERROR: '$ref' is not a local branch in '$r'" >&2
		exit 2
	fi
	repos+=("$r")
	refs+=("$ref")
	if [ "$ref" = HEAD ]; then
		names+=("$(basename "$r"):$(git -C "$r" rev-parse --abbrev-ref HEAD)")
	else
		names+=("$(basename "$r"):$ref")
	fi
done
nrepos=${#repos[@]}

tmp=$(mktemp -d)

# ---- remember where each repo is, and make sure it is safe to switch ---------
declare -A orig_branch=() orig_sha=()
for r in "${repos[@]}"; do
	[ -n "${orig_sha[$r]:-}" ] && continue
	orig_sha[$r]=$(git -C "$r" rev-parse HEAD)
	orig_branch[$r]=$(git -C "$r" symbolic-ref --quiet --short HEAD || true)
done

restore() {
	local r cur
	for r in "${!orig_sha[@]}"; do
		if [ -n "${orig_branch[$r]}" ]; then
			cur=$(git -C "$r" symbolic-ref --quiet --short HEAD || true)
			[ "$cur" = "${orig_branch[$r]}" ] && continue
			echo "Switching $(basename "$r") back to ${orig_branch[$r]}" >&2
			git -C "$r" switch -q "${orig_branch[$r]}" ||
				echo "WARNING: could not switch $r back to ${orig_branch[$r]}" >&2
		else
			[ "$(git -C "$r" rev-parse HEAD)" = "${orig_sha[$r]}" ] && continue
			echo "Switching $(basename "$r") back to detached ${orig_sha[$r]:0:10}" >&2
			git -C "$r" switch -q --detach "${orig_sha[$r]}" ||
				echo "WARNING: could not switch $r back to ${orig_sha[$r]}" >&2
		fi
	done
}

cleanup() {
	((SWITCH)) && restore
	rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

if ((SWITCH)); then
	unsafe=0
	for r in "${!orig_sha[@]}"; do
		if ! git -C "$r" diff --quiet HEAD --; then
			echo "ERROR: $r has uncommitted changes to tracked files; not switching" >&2
			unsafe=1
		fi
		for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer rebase-merge rebase-apply; do
			# --git-path is relative to the repo, so test it from inside the repo
			if (cd "$r" && [ -e "$(git rev-parse --git-path "$f")" ]); then
				echo "ERROR: $r has a merge/rebase/cherry-pick in progress ($f); not switching" >&2
				unsafe=1
			fi
		done
	done
	if ((unsafe)); then
		echo "Commit or stash the changes first, or run without -S to read the branches without switching." >&2
		SWITCH=0 # nothing was switched, nothing to restore
		exit 2
	fi
fi

FORMAT_RE='^BSP-[0-9]+ CVE-[0-9]{4}-[0-9]+ +[^ ]'
MARK_TEXT='mark affected code' # subject text starting with this = "mark affected code" commit (no "*" in the table)
CVE_RE='CVE-[0-9]{4}-[0-9]+'

problems=0
problem() { problems=$((problems + 1)); }

declare -a keys=() badfmt=() heads=()
declare -A desc=()   # desc[key]   = subject, for display
declare -A term=()   # term[key]   = string used to search for the commit
declare -A pos=()    # pos[i|key]  = position in target i (1 = newest)
declare -A sha=()    # sha[i|key]  = commit hash in target i
declare -A label=()  # label[i|p]  = short label of commit at position p in target i

# ---- switch to each target and collect its last N commits -------------------
for ((i = 0; i < nrepos; i++)); do
	r=${repos[$i]}
	ref=${refs[$i]}
	if ((SWITCH)) && [ "$ref" != HEAD ]; then
		cur=$(git -C "$r" symbolic-ref --quiet --short HEAD || true)
		if [ "$cur" != "$ref" ]; then
			echo "git switch: ${names[i]}" >&2
			if ! git -C "$r" switch -q "$ref"; then
				echo "ERROR: git switch to '$ref' failed in '$r'" >&2
				exit 2
			fi
		fi
	fi
	heads[i]=$(git -C "$r" rev-parse --short "$ref")

	unset occ
	declare -A occ=()
	: >"$tmp/order.$i"
	p=0
	while read -r h; do
		p=$((p + 1))
		subject=$(git -C "$r" log -1 --format=%s "$h")
		git -C "$r" log -1 --format=%B "$h" >"$tmp/msg.$i.$h"

		cve=$(grep -oE "$CVE_RE" <<<"$subject" | head -n1)
		if [ -n "$cve" ]; then
			base=$cve
		else
			base="NOCVE-$(md5sum <<<"$subject" | cut -c1-12)"
		fi
		occ[$base]=$((${occ[$base]:-0} + 1))
		key=$base
		[ "${occ[$base]}" -gt 1 ] && key="$base (#${occ[$base]})"

		if [ -z "${desc[$key]:-}" ]; then
			keys+=("$key")
			desc[$key]=$subject
			term[$key]=${cve:-$subject}
		fi
		pos[$i|$key]=$p
		sha[$i|$key]=$h
		echo "$key" >>"$tmp/order.$i"

		if [[ $subject =~ $FORMAT_RE ]]; then
			# text after "BSP-<id> CVE-<id>", case-insensitive: "*" = fix, " " = mark
			text=$(sed -E 's/^BSP-[0-9]+ CVE-[0-9]{4}-[0-9]+ +//' <<<"$subject")
			if [[ ${text,,} == "$MARK_TEXT"* ]]; then fix=" "; else fix="*"; fi
			label[$i|$p]="$fix$(cut -d' ' -f1,2 <<<"$subject")"
		else
			label[$i|$p]="!! ${subject:0:21}"
			badfmt+=("${names[i]} #$p ${h:0:10}  $subject")
		fi
	done < <(git -C "$r" log -n "$N" --format=%H "$ref")
done

short() { local s=${desc[$1]}; [ ${#s} -gt 100 ] && s="${s:0:97}..."; echo "$s"; }

# ---- overview ---------------------------------------------------------------
echo
echo "${BOLD}Checking the last $N commits$( ((SWITCH)) && echo ' (with git switch)')${RESET}"
for ((i = 0; i < nrepos; i++)); do
	printf '  [%d] %-40s at %s\n' "$((i + 1))" "${names[i]}" "${heads[i]}"
done

echo
echo "${BOLD}Commits by position (1 = newest, * before # = row differs,"
echo "*BSP-x CVE-y = fix, BSP-x CVE-y without * = \"$MARK_TEXT...\")${RESET}"
W=26
printf '    %-3s' '#'
for ((i = 0; i < nrepos; i++)); do printf ' %-*s' "$W" "[$((i + 1))]"; done
echo
for ((p = 1; p <= N; p++)); do
	row=()
	differs=0
	for ((i = 0; i < nrepos; i++)); do
		l=${label[$i|$p]:-(none)}
		row+=("$l")
		[ "$l" != "${row[0]}" ] && differs=1
	done
	if ((differs)); then printf '%s  * %-3s' "$YELLOW" "$p"; else printf '    %-3s' "$p"; fi
	for l in "${row[@]}"; do printf ' %-*s' "$W" "$l"; done
	((differs)) && printf '%s' "$RESET"
	echo
done

# ---- 1. subject format ------------------------------------------------------
echo
echo "${BOLD}1. Subject format${RESET}"
if ((${#badfmt[@]})); then
	for b in "${badfmt[@]}"; do
		echo "  ${RED}BAD FORMAT${RESET} $b"
		problem
	done
else
	echo "  ${GREEN}OK${RESET} all subjects match 'BSP-<id> CVE-<yyyy>-<nnnnn> <text>'"
fi

# ---- 2. missing commits -----------------------------------------------------
locate() { # locate <target index> <key>: where is the commit, if not in the last N?
	local r=${repos[$1]} ref=${refs[$1]} t=${term[$2]} p h br
	p=$(git -C "$r" log -n "$DEPTH" --format=%s "$ref" | grep -nF -- "$t" | head -n1 | cut -d: -f1)
	if [ -n "$p" ]; then
		echo "found further back in the branch at position $p (outside the last $N)"
		return
	fi
	h=$(git -C "$r" log --branches -n1 -F --grep="$t" --format=%h)
	if [ -n "$h" ]; then
		br=$(git -C "$r" branch --contains "$h" --format='%(refname:short)' | tr '\n' ' ')
		echo "not in the last $DEPTH commits of the branch; found as $h on local branch(es): $br"
	else
		echo "not found in the last $DEPTH commits of the branch nor on any local branch"
	fi
}

echo
echo "${BOLD}2. Missing commits${RESET}"
missing=0
for key in "${keys[@]}"; do
	for ((i = 0; i < nrepos; i++)); do
		[ -n "${pos[$i|$key]:-}" ] && continue
		missing=1
		problem
		echo "  ${RED}MISSING${RESET} in ${names[i]}: $(short "$key")"
		echo "          -> $(locate "$i" "$key")"
	done
done
((missing)) || echo "  ${GREEN}OK${RESET} every commit is present in the last $N of all branches"

# ---- 3. commit messages -----------------------------------------------------
echo
echo "${BOLD}3. Commit messages (subject + body)${RESET}"
msgdiff=0
for key in "${keys[@]}"; do
	ref=""
	for ((i = 0; i < nrepos; i++)); do
		[ -z "${sha[$i|$key]:-}" ] && continue
		f="$tmp/msg.$i.${sha[$i|$key]}"
		if [ -z "$ref" ]; then
			ref=$i
			reff=$f
			continue
		fi
		if ! cmp -s "$reff" "$f"; then
			msgdiff=1
			problem
			echo "  ${RED}DIFFERENT${RESET} $(short "$key")"
			echo "     ${names[ref]} ${sha[$ref|$key]:0:10} vs ${names[i]} ${sha[$i|$key]:0:10}:"
			diff -u --label "${names[ref]}" --label "${names[i]}" "$reff" "$f" | sed 's/^/       /'
		fi
	done
done
((msgdiff)) || echo "  ${GREEN}OK${RESET} matching commits have identical messages in all branches"

# ---- 4. order ---------------------------------------------------------------
echo
echo "${BOLD}4. Order of the commits common to all branches${RESET}"
: >"$tmp/common"
for key in "${keys[@]}"; do
	all=1
	for ((i = 0; i < nrepos; i++)); do [ -z "${pos[$i|$key]:-}" ] && all=0; done
	((all)) && echo "$key" >>"$tmp/common"
done
if [ ! -s "$tmp/common" ]; then
	echo "  ${YELLOW}SKIPPED${RESET} no commit is common to all branches"
else
	for ((i = 0; i < nrepos; i++)); do grep -Fx -f "$tmp/common" "$tmp/order.$i" >"$tmp/corder.$i"; done
	orderdiff=0
	for ((i = 1; i < nrepos; i++)); do
		if ! cmp -s "$tmp/corder.0" "$tmp/corder.$i"; then
			orderdiff=1
			problem
			echo "  ${RED}DIFFERENT ORDER${RESET} ${names[0]} vs ${names[i]}:"
			echo "     ${names[0]}: $(tr '\n' ' ' <"$tmp/corder.0")"
			echo "     ${names[i]}: $(tr '\n' ' ' <"$tmp/corder.$i")"
		fi
	done
	((orderdiff)) || echo "  ${GREEN}OK${RESET} $(wc -l <"$tmp/common") common commits, same order in all branches"
fi

# ---- summary ----------------------------------------------------------------
echo
if ((problems)); then
	echo "${RED}${BOLD}RESULT: $problems problem(s) found${RESET}"
	exit 1
fi
echo "${GREEN}${BOLD}RESULT: all $nrepos branches match on the last $N commits${RESET}"
exit 0

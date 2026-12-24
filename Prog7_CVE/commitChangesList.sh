#!/usr/bin/env bash
#
# commitChangesList.sh - for every repo/branch pair in file_listing_repos_and_branches_for_Kernel.md:
# switch to the branch, "git pull --rebase", then record the range of local commits not yet
# pushed: from the last commit on origin (the upstream branch) to the local HEAD.
#
# Output: a comment header line naming the columns, then one line per pair, e.g.:
#   # repo       branch                       = from pushed_commit                            to local_commit
#   lke          ti-rt-linux-5.10.y           = from c9f59ac9...148 to 85513c70...337
#
# It never pushes, commits or resets. "git pull --rebase" may rebase the local unpushed
# commits onto the new origin commits; if the rebase stops on a conflict it is aborted
# (git rebase --abort), so the branch is left as it was.
# At the end (also on error or Ctrl-C) every repo is switched back to its original branch.
#
# Environment (for testing): CVE_LIST_MD = file with the repo/branch table
# (default: file_listing_repos_and_branches_for_Kernel.md next to this script).

set -u

# column names of the header line of the output file, and the comment mark it starts with
HDR_COMMENT='# '
HDR_REPO=repo HDR_BRANCH=branch HDR_PUSHED=pushed_commit HDR_LOCAL=local_commit

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIST_MD=${CVE_LIST_MD:-$script_dir/file_listing_repos_and_branches_for_Kernel.md}
OUT=$script_dir/commitChangesList.txt

usage() {
	cat <<EOF
Usage: $(basename "$0") [-o FILE] [-h]

For each repo/branch pair in the table of $(basename "$LIST_MD") (repos next to this script):
  1. git switch <branch>
  2. git pull --rebase
  3. pushed_commit = last commit on origin   (<branch>@{upstream})
     local_commit  = local HEAD
  4. check that local_commit is ahead of pushed_commit
and write to the output file a header line naming the columns, marked as a comment
with "$HDR_COMMENT", then one line per pair:
  # repo  branch    = from pushed_commit  to local_commit
  <repo>  <branch>  = from <pushed_commit> to <local_commit>
A pair whose HEAD is not ahead (nothing to push) or that failed gets a "# WARNING"/"ERROR" note.

Options:
  -o FILE   output file (default: $OUT)
  -h        show this help

Before doing anything, every repo must have no uncommitted changes to tracked files and no
merge/rebase/cherry-pick in progress; otherwise it exits with 2 and changes nothing.

Exit status: 0 every pair ahead of origin, 1 some pair not ahead or failed, 2 usage/setup error.
EOF
}

while getopts "o:h" opt; do
	case $opt in
	o) OUT=$OPTARG ;;
	h) usage; exit 0 ;;
	*) usage >&2; exit 2 ;;
	esac
done
shift $((OPTIND - 1))
[ $# -eq 0 ] || { usage >&2; exit 2; }

cd "$script_dir" || exit 2

# ---- read the repo/branch pairs (same table as check_cve_commits.sh) ----------
[ -f "$LIST_MD" ] || { echo "ERROR: $LIST_MD not found" >&2; exit 2; }
mapfile -t PAIRS < <(sed -nE 's/^\|[[:space:]]*[0-9]+[[:space:]]*\|[[:space:]]*`([^`]+)`[[:space:]]*\|[[:space:]]*`([^`]+)`.*$/\1:\2/p' "$LIST_MD")
((${#PAIRS[@]})) || { echo "ERROR: no repo/branch pairs found in $LIST_MD" >&2; exit 2; }

# ---- remember where each repo is, and make sure it is safe to switch ----------
declare -A orig_branch=() orig_sha=()
unsafe=0
for p in "${PAIRS[@]}"; do
	r=${p%%:*}
	[ -n "${orig_sha[$r]:-}" ] && continue
	if ! git -C "$r" rev-parse --git-dir >/dev/null 2>&1; then
		echo "ERROR: '$r' is not a git repository" >&2
		exit 2
	fi
	orig_sha[$r]=$(git -C "$r" rev-parse HEAD)
	orig_branch[$r]=$(git -C "$r" symbolic-ref --quiet --short HEAD || true)
	if ! git -C "$r" diff --quiet HEAD --; then
		echo "ERROR: $r has uncommitted changes to tracked files" >&2
		unsafe=1
	fi
	for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer rebase-merge rebase-apply; do
		if (cd "$r" && [ -e "$(git rev-parse --git-path "$f")" ]); then
			echo "ERROR: $r has a merge/rebase/cherry-pick in progress ($f)" >&2
			unsafe=1
		fi
	done
done
if ((unsafe)); then
	echo "Commit or stash the changes first. Nothing was switched or pulled." >&2
	exit 2
fi

restore() {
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

# column widths, from the longest repo and branch names (at least as wide as the header names;
# the comment mark is part of the first column, so the header columns stay aligned)
wr=$((${#HDR_COMMENT} + ${#HDR_REPO})) wb=${#HDR_BRANCH}
for p in "${PAIRS[@]}"; do
	r=${p%%:*} b=${p#*:}
	((${#r} > wr)) && wr=${#r}
	((${#b} > wb)) && wb=${#b}
done

: >"$OUT" || exit 2
problems=0

line() { # repo branch text
	printf "%-${wr}s  %-${wb}s = %s\n" "$1" "$2" "$3" | tee -a "$OUT"
}

# header, marked as a comment: pushed_commit padded to the width of a full hash (40), so the names sit over the hashes
line "$HDR_COMMENT$HDR_REPO" "$HDR_BRANCH" "$(printf 'from %-40s to %s' "$HDR_PUSHED" "$HDR_LOCAL")"

for p in "${PAIRS[@]}"; do
	r=${p%%:*} b=${p#*:}
	echo "==== $r  $b" >&2

	if ! git -C "$r" switch -q "$b"; then
		line "$r" "$b" "ERROR: git switch failed"
		problems=$((problems + 1))
		continue
	fi

	if ! git -C "$r" pull --rebase; then
		if (cd "$r" && { [ -e "$(git rev-parse --git-path rebase-merge)" ] ||
			[ -e "$(git rev-parse --git-path rebase-apply)" ]; }); then
			echo "Rebase stopped: aborting it, $b is left as before the pull" >&2
			git -C "$r" rebase --abort
		fi
		line "$r" "$b" "ERROR: git pull --rebase failed"
		problems=$((problems + 1))
		continue
	fi

	if ! pushed_commit=$(git -C "$r" rev-parse --verify --quiet "$b@{upstream}"); then
		line "$r" "$b" "ERROR: no upstream (origin) branch set"
		problems=$((problems + 1))
		continue
	fi
	local_commit=$(git -C "$r" rev-parse HEAD)

	ahead=$(git -C "$r" rev-list --count "$pushed_commit..$local_commit")
	behind=$(git -C "$r" rev-list --count "$local_commit..$pushed_commit")
	text="from $pushed_commit to $local_commit"
	if ((ahead == 0 || behind > 0)); then
		text+="   # WARNING: not ahead of origin (ahead $ahead, behind $behind)"
		problems=$((problems + 1))
	else
		echo "$ahead commit(s) not yet pushed" >&2
	fi
	line "$r" "$b" "$text"
done

echo >&2
echo "Saved to $OUT" >&2
((problems)) && { echo "$problems pair(s) with warnings or errors" >&2; exit 1; }
exit 0

#!/usr/bin/env bash
# Save the Highest-priority CVE tickets assigned to me into a text file,
# in two sections: status Analysis, then status Closed.
# At the end the Analysis section is also shown on the terminal.
#
# Credentials (never stored in this script):
#   JIRA_EMAIL      your Atlassian login e-mail
#   JIRA_API_TOKEN  an API token from https://id.atlassian.com/manage-profile/security/api-tokens
# Alternatively put both in ~/.config/jira_credentials (chmod 600):
#   JIRA_EMAIL=you@example.com
#   JIRA_API_TOKEN=xxxxxxxx
#
# Usage: ./workInProgress_CVEs.sh [-o output_file] [-h]
#   default output file: workInProgress_CVEs.txt, in the folder of this script

set -euo pipefail

JIRA_URL="https://exorint.atlassian.net"
BASE_JQL='project = BSP AND issuetype = CVE AND priority = Highest AND assignee = currentUser()'
ORDER='ORDER BY duedate ASC, updated DESC'
# Fields: CVE Code, CVE Package Name, CVE Rating
FIELDS='["summary","status","duedate","updated","customfield_10168","customfield_10152","customfield_10144"]'
OUT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/workInProgress_CVEs.txt"
CRED_FILE="$HOME/.config/jira_credentials"

usage() { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; }

while getopts "o:h" opt; do
    case $opt in
        o) OUT=$OPTARG ;;
        h) usage; exit 0 ;;
        *) usage; exit 1 ;;
    esac
done

for cmd in curl jq; do
    command -v "$cmd" >/dev/null || { echo "error: '$cmd' is not installed" >&2; exit 1; }
done

if [[ -z "${JIRA_EMAIL:-}" || -z "${JIRA_API_TOKEN:-}" ]] && [[ -r "$CRED_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$CRED_FILE"
fi
if [[ -z "${JIRA_EMAIL:-}" || -z "${JIRA_API_TOKEN:-}" ]]; then
    echo "error: set JIRA_EMAIL and JIRA_API_TOKEN (or create $CRED_FILE); see -h" >&2
    exit 1
fi

# Run one JQL search, following pagination; prints one TSV line per issue:
# key, CVE, rating, package, due, updated, summary
search() {
    local jql=$1 token="" body resp
    while :; do
        body=$(jq -n --arg jql "$jql" --arg tok "$token" --argjson fields "$FIELDS" \
            '{jql: $jql, fields: $fields, maxResults: 100}
             + (if $tok == "" then {} else {nextPageToken: $tok} end)')
        # Credentials are passed through a process-substitution config file, so they never appear on the command line.
        resp=$(curl -sS --fail-with-body \
            --config <(printf 'user = "%s:%s"\n' "$JIRA_EMAIL" "$JIRA_API_TOKEN") \
            -H 'Accept: application/json' -H 'Content-Type: application/json' \
            -X POST "$JIRA_URL/rest/api/3/search/jql" --data "$body") || {
            echo "error: Jira request failed:" >&2; echo "$resp" >&2; return 1; }
        jq -r '.issues[] | [
                .key,
                (.fields.customfield_10168 // .fields.summary),
                (.fields.customfield_10144 // "-" | tostring),
                (.fields.customfield_10152 // "-"),
                (.fields.duedate // "-"),
                (.fields.updated // "-" | .[0:10]),
                .fields.summary
              ] | @tsv' <<<"$resp"
        token=$(jq -r '.nextPageToken // empty' <<<"$resp")
        [[ -z "$token" || $(jq -r '.isLast // true' <<<"$resp") == true ]] && break
    done
}

section() {
    local title=$1 status=$2 rows n
    rows=$(search "$BASE_JQL AND status = \"$status\" $ORDER")
    n=$( [[ -z "$rows" ]] && echo 0 || wc -l <<<"$rows")
    echo "=== $title (status = $status): $n ticket(s) ==="
    {
        printf 'KEY\tCVE\tRATING\tPACKAGE\tDUE\tUPDATED\tSUMMARY\n'
        if [[ -n "$rows" ]]; then printf '%s\n' "$rows"; fi
    } | column -t -s $'\t'
    echo
}

tmp=$(mktemp "${OUT}.XXXXXX")
trap 'rm -f "$tmp"' EXIT
{
    echo "# Highest-priority CVE tickets assigned to $JIRA_EMAIL"
    echo "# Generated $(date '+%Y-%m-%d %H:%M') from $JIRA_URL"
    echo "# JQL: $BASE_JQL AND status = <status>"
    echo
    section "1. Work in progress" "Analysis"
    section "2. Closed" "Closed"
} >"$tmp"
mv "$tmp" "$OUT"
trap - EXIT
echo "Saved to $OUT"
echo
# show the Analysis section: from its title to the blank line that ends it
sed -n '/^=== 1\. /,/^$/p' "$OUT"

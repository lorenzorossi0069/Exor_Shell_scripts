# workInProgress_CVEs.sh — design notes

Notes for (re)producing `workInProgress_CVEs.sh`, the script that saves the user's
Highest-priority CVE tickets from Jira into a text file.

## Purpose

Have a local, readable list of the CVE tickets the user is working on and of the ones already
closed, to check progress without opening Jira.

## Usage

```sh
./workInProgress_CVEs.sh [-o output_file] [-h]
```

Default output file: `workInProgress_CVEs.txt` in the folder of the script, wherever it is launched
from. A relative name given with `-o` is relative to the current directory. `-h` prints the header
comment of the script (lines 2–14) as help.

## Requirements

1. **Query:** Jira `https://exorint.atlassian.net`, base JQL
   `project = BSP AND issuetype = CVE AND priority = Highest AND assignee = currentUser()`,
   sorted `ORDER BY duedate ASC, updated DESC`.
2. **Two sections, in this order:**
   1. `1. Work in progress` — `status = "Analysis"`,
   2. `2. Closed` — `status = "Closed"`.

   Each section starts with `=== <title> (status = <status>): <n> ticket(s) ===`, followed by a
   table aligned with `column -t`.
3. **Columns:** `KEY CVE RATING PACKAGE DUE UPDATED SUMMARY`, from these fields:
   | Column  | Field |
   |---------|-------|
   | CVE     | `customfield_10168` (CVE Code), otherwise the summary |
   | RATING  | `customfield_10144` (CVE Rating), otherwise `-` |
   | PACKAGE | `customfield_10152` (CVE Package Name), otherwise `-` |
   | DUE     | `duedate`, otherwise `-` |
   | UPDATED | `updated`, date only (first 10 characters) |
4. **All matching tickets**, not just the first page: `POST /rest/api/3/search/jql` with
   `maxResults: 100`, following `nextPageToken` until `isLast` is true or there is no token.
5. **File header:** `# Highest-priority CVE tickets assigned to <email>`, the generation date
   and site, and the JQL used (with `<status>` as a placeholder).
6. **Safe write:** write to a temporary file next to the output (`mktemp "<out>.XXXXXX"`) and
   `mv` it into place only at the end; the temporary file is removed on failure. At the end print
   `Saved to <file>`.
7. **Show the Analysis section at the end:** after `Saved to <file>`, print section 1 (title and
   table) on the terminal. It is read back from the saved file with `sed`, from the line starting
   with `=== 1. ` to the next blank line, so changing the section title number or the blank line
   after each section would break it. The file itself still has both sections.
8. **Tools:** `bash`, `curl`, `jq`, `column`. It stops at the start if `curl` or `jq` is missing.
   `set -euo pipefail`.

## Credentials

Never stored in the script.

1. The `JIRA_EMAIL` and `JIRA_API_TOKEN` environment variables, otherwise
2. `~/.config/jira_credentials` (chmod 600), loaded with **`source`**. Because it is run by the
   shell, a line like `JIRA_API_TOKEN=$(cat /home/me/.config/api-token-till-1-2-2027.tok)` works
   here. `first_new_cve_links.py` reads the same file without a shell and handles only that
   `$(cat <file>)` form: keep the file to plain `KEY=value` or `KEY=$(cat <file>)` lines so
   that both scripts can read it.
3. With neither, exit with an error pointing to `-h`.

The credentials are passed to `curl` through a process-substitution config file
(`--config <(printf 'user = "%s:%s"\n' …)`), so they never appear on the command line
(`ps`) or in the shell history.

## Errors

`curl --fail-with-body`: an HTTP error stops the script with `error: Jira request failed:` and
Jira's answer.

**Known limitation:** wrong or expired credentials are not detected. Jira answers a search with
bad credentials as if it came from an anonymous user (HTTP 200, no issues), so the script writes
a file with `0 ticket(s)` in both sections. `first_new_cve_links.py` avoids this by calling
`GET /rest/api/3/myself` first (see `first_new_cve_links.md`); the same check could be added here.
If both sections are unexpectedly empty, check the token first.

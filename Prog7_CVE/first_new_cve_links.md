# first_new_cve_links.py — design notes

Notes for (re)producing `first_new_cve_links.py`, the script that reads the first new
high-priority CVE ticket of a Jira search page and prints the links in its description.

## Purpose

Start work on the next CVE quickly: from the Jira search page the user already has open
(usually filter 15287), find the first ticket with `priority = Highest` and `status = New`
in the page's sort order, and list the links in its description (NVD, Ubuntu, cve.org, …),
which point to the upstream fix.

## Usage

```sh
./first_new_cve_links.py '<jira issues URL>' [--priority Highest] [--status New]
```

The URL must be quoted: it contains `&`. Example: the filter 15287 page,
`https://exorint.atlassian.net/issues?filter=15287&jql=project%20%3D%20%22BSP%22…`.
`--status Analysis` gives the Highest tickets already in analysis (the ones assigned to the user).

## Requirements

1. **Input is a Jira search page URL.** Take its `jql` parameter. If there is none, use
   `filter = <id>` from its `filter` parameter. With neither, exit with an error.
   Other parameters (e.g. `selectedIssue`) are ignored.
2. **Add the conditions to the page's query, keeping its sort order:** split the JQL at
   `ORDER BY` (case-insensitive), wrap the WHERE part in parentheses, and add
   `AND priority = "<priority>" AND status = "<status>"`, then append the original `ORDER BY`.
   Defaults: `Highest`, `New`; both can be changed with `--priority` / `--status`.
3. **Read only the first ticket:** `POST /rest/api/3/search/jql` with `maxResults: 1` and the
   fields `summary`, `status`, `priority`, `description`.
4. **Output:** key and summary, `priority / status`, the browse URL, then
   `Links in description (<n>):` and one link per line.
5. **Links** are collected from the description in Atlassian Document Format, in document order,
   without duplicates:
   - `url` of `inlineCard` / `blockCard` / `embedCard` nodes,
   - `href` of `link` marks,
   - plain `http(s)://` URLs inside text nodes (trailing `.,;:` removed).
6. **No ticket found:** print `No ticket with priority = … and status = ….` and the full JQL used,
   exit 0.
7. **Only the Python standard library** (no `requests`, no `jq`).

## Credentials

Never stored in the script. The same sources as `workInProgress_CVEs.sh`:

1. The `JIRA_EMAIL` and `JIRA_API_TOKEN` environment variables, otherwise
2. `~/.config/jira_credentials` (chmod 600), with `KEY=value` lines. Comments (`#`) and blank
   lines are skipped, and quotes around the value are removed.
   - A value written as `$(cat <file>)`, e.g.
     `JIRA_API_TOKEN=$(cat /home/me/.config/api-token-till-1-2-2027.tok)`, is read from that file
     (`~` and `$VARS` in the path are expanded, and the content is stripped). This keeps the file
     usable with `source` by `workInProgress_CVEs.sh`. An unreadable file is an error.
     No other shell syntax is interpreted.
3. With neither, exit with an error pointing to `-h`.

Authentication is HTTP Basic `email:token`. API tokens:
https://id.atlassian.com/manage-profile/security/api-tokens

## Login check (why it exists)

Jira does **not** reject a search made with bad credentials: it runs it as an anonymous user,
who cannot see the BSP project, and returns HTTP 200 with no issues. The script would then say
"No ticket …", which hides the real problem. (This happened twice: once with a truncated token,
then with a `$(cat …)` line that was being sent literally as the token.)

So before the search, the script calls `GET /rest/api/3/myself`:
- 401 / 403 → `error: Jira rejected the credentials (HTTP <code>): check JIRA_EMAIL and
  JIRA_API_TOKEN …`, exit 1;
- another HTTP error, or the site cannot be reached → error, exit 1.

## Errors

Every error goes through `sys.exit("error: …")` (message on stderr, exit code 1). HTTP errors
show at most the first 500 characters of Jira's answer. The token is never printed.

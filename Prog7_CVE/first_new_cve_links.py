#!/usr/bin/env python3
"""Show the links in the description of the first Highest/New ticket of a Jira search page.

Usage:
    ./first_new_cve_links.py '<jira issues URL>' [--priority Highest] [--status New]

The URL is a Jira search page, e.g.
    https://exorint.atlassian.net/issues?filter=15287&jql=project+%3D+%22BSP%22...
Its JQL (or, if it has none, its filter id) is taken, "priority = Highest AND
status = New" is added, and the first ticket in the page's sort order is read.
Quote the URL: it contains '&'.

Credentials (never stored in this script), same as workInProgress_CVEs.sh:
    JIRA_EMAIL, JIRA_API_TOKEN environment variables, or
    ~/.config/jira_credentials (chmod 600) with lines JIRA_EMAIL=... JIRA_API_TOKEN=...
    (a value may also be $(cat <file>): the token is then read from that file).
Rejected credentials stop the script with an error (Jira would otherwise run the
search anonymously and find no ticket).
API token: https://id.atlassian.com/manage-profile/security/api-tokens
"""

import argparse
import base64
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

CRED_FILE = os.path.expanduser("~/.config/jira_credentials")
URL_RE = re.compile(r"https?://[^\s<>\"'\]\)|]+")


CAT_RE = re.compile(r"^\$\(\s*cat\s+(['\"]?)(.+?)\1\s*\)$")


def expand_cat(value):
    """Turn a '$(cat <file>)' value, as written for the shell, into the file's content."""
    m = CAT_RE.match(value)
    if not m:
        return value
    path = os.path.expanduser(os.path.expandvars(m.group(2)))
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError as e:
        sys.exit(f"error: cannot read {path} (named in {CRED_FILE}): {e.strerror}")


def load_credentials():
    email = os.environ.get("JIRA_EMAIL")
    token = os.environ.get("JIRA_API_TOKEN")
    if (not email or not token) and os.path.isfile(CRED_FILE):
        with open(CRED_FILE) as f:
            values = {}
            for line in f:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    k, v = line.split("=", 1)
                    values[k.strip()] = expand_cat(v.strip().strip("'\""))
        email = email or values.get("JIRA_EMAIL")
        token = token or values.get("JIRA_API_TOKEN")
    if not email or not token:
        sys.exit(f"error: set JIRA_EMAIL and JIRA_API_TOKEN (or create {CRED_FILE}); see -h")
    return email, token


def build_jql(page_url, priority, status):
    """Return (site base URL, JQL) from a Jira search page URL."""
    u = urllib.parse.urlsplit(page_url)
    if u.scheme not in ("http", "https") or not u.netloc:
        sys.exit(f"error: not a URL: {page_url}")
    query = urllib.parse.parse_qs(u.query)
    jql = (query.get("jql") or [""])[0].strip()
    if not jql and query.get("filter"):
        jql = f"filter = {query['filter'][0]}"
    if not jql:
        sys.exit("error: the URL has neither a 'jql' nor a 'filter' parameter")

    # Keep the page's ORDER BY; add our conditions to the WHERE part.
    m = re.search(r"\border\s+by\b", jql, re.IGNORECASE)
    where, order = (jql[:m.start()].strip(), jql[m.start():].strip()) if m else (jql, "")
    extra = f'priority = "{priority}" AND status = "{status}"'
    jql = f"({where}) AND {extra}" if where else extra
    if order:
        jql += " " + order
    return f"{u.scheme}://{u.netloc}", jql


def jira_post(base, path, body, auth):
    req = urllib.request.Request(
        base + path,
        data=json.dumps(body).encode(),
        method="POST",
        headers={"Authorization": "Basic " + auth,
                 "Accept": "application/json",
                 "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        sys.exit(f"error: Jira returned HTTP {e.code}: {e.read().decode(errors='replace')[:500]}")
    except urllib.error.URLError as e:
        sys.exit(f"error: cannot reach {base}: {e.reason}")


def check_login(base, auth):
    """Exit unless Jira accepts the credentials: a search with bad ones returns no ticket, not an error."""
    req = urllib.request.Request(base + "/rest/api/3/myself",
                                 headers={"Authorization": "Basic " + auth, "Accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60):
            return
    except urllib.error.HTTPError as e:
        if e.code in (401, 403):
            sys.exit(f"error: Jira rejected the credentials (HTTP {e.code}): check JIRA_EMAIL and "
                     f"JIRA_API_TOKEN (environment or {CRED_FILE}); the token may be wrong or expired")
        sys.exit(f"error: Jira returned HTTP {e.code} on login check: {e.read().decode(errors='replace')[:500]}")
    except urllib.error.URLError as e:
        sys.exit(f"error: cannot reach {base}: {e.reason}")


def links_in_adf(node, found):
    """Collect URLs from an Atlassian Document Format tree, in document order."""
    if isinstance(node, dict):
        attrs = node.get("attrs") or {}
        if node.get("type") in ("inlineCard", "blockCard", "embedCard") and attrs.get("url"):
            found.append(attrs["url"])
        for mark in node.get("marks") or []:
            if mark.get("type") == "link" and (mark.get("attrs") or {}).get("href"):
                found.append(mark["attrs"]["href"])
        if node.get("type") == "text":
            found.extend(u.rstrip(".,;:") for u in URL_RE.findall(node.get("text", "")))
        for child in node.get("content") or []:
            links_in_adf(child, found)
    elif isinstance(node, list):
        for child in node:
            links_in_adf(child, found)
    return found


def unique(seq):
    seen = set()
    return [x for x in seq if not (x in seen or seen.add(x))]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("url", help="Jira search page URL (quote it)")
    ap.add_argument("--priority", default="Highest")
    ap.add_argument("--status", default="New")
    args = ap.parse_args()

    base, jql = build_jql(args.url, args.priority, args.status)
    email, token = load_credentials()
    auth = base64.b64encode(f"{email}:{token}".encode()).decode()
    check_login(base, auth)

    resp = jira_post(base, "/rest/api/3/search/jql",
                     {"jql": jql, "maxResults": 1,
                      "fields": ["summary", "status", "priority", "description"]}, auth)
    issues = resp.get("issues") or []
    if not issues:
        print(f"No ticket with priority = {args.priority} and status = {args.status}.\nJQL: {jql}")
        return

    issue = issues[0]
    f = issue["fields"]
    print(f"{issue['key']}  {f.get('summary', '')}")
    print(f"  {(f.get('priority') or {}).get('name', '-')} / {(f.get('status') or {}).get('name', '-')}")
    print(f"  {base}/browse/{issue['key']}")
    links = unique(links_in_adf(f.get("description"), []))
    print(f"\nLinks in description ({len(links)}):")
    for link in links:
        print(f"  {link}")


if __name__ == "__main__":
    main()

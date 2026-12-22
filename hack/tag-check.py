#!/usr/bin/env python3
"""tag-check: which key=value tags do repositories really carry on GitHub, and are they the expected ones?

READ-ONLY. It sends GET requests only, to the API host you name, and nothing else:

    GET /orgs/{org}/properties/schema      the organization's custom property definitions
    GET /orgs/{org}/properties/values      the values set on repositories (paginated by Link header)
    GET /orgs/{org}/repos                  repository names and visibility (paginated by Link header)

Usage:
    GH_TOKEN=... python3 -I hack/tag-check.py --org ORG --expect expected.json
    GH_TOKEN=... python3 -I hack/tag-check.py --org ORG --report [--json]
    (--api-url https://ghe.example.com/api/v3 for GitHub Enterprise Server; https only)

expected.json:  {"repo-name": {"key": "value" | ["v1", "v2"] | null}}   (null = must be unset)

The token is read from GH_TOKEN or GITHUB_TOKEN, never from an argument, and never printed.
Exit codes: 0 everything as expected, 1 a difference, 2 could not check.
"""
import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

DEFAULT_API = "https://api.github.com"
MAX_PAGES = 1000
ORG_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
NEXT_RE = re.compile(r'<([^>]*)>\s*;\s*rel="next"')
# GitHub, "Managing custom properties for repositories in your organization".
# Always used with fullmatch: `$` would also accept a trailing newline.
KEY_RE = re.compile(r"[A-Za-z0-9_$#-]{1,75}")
VALUE_RE = re.compile(r"[\x20\x21\x23-\x7e]{1,75}")  # printable ASCII except the double quote


class CheckError(Exception):
    """Could not check (exit 2). The message never holds the token."""


# ---------------------------------------------------------------- HTTP (GET only)

class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None  # a redirect is never followed, so the token cannot be sent elsewhere


_opener = urllib.request.build_opener(_NoRedirect)


def build_request(url, token):
    """The only request this tool can build: a GET with no body."""
    return urllib.request.Request(
        url,
        headers={
            "Authorization": "Bearer " + token,
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "tag-check",
        },
        method="GET",
    )


def make_http_get(token):
    def http_get(url):
        """-> (status, headers dict with lower-case names, body bytes)."""
        try:
            with _opener.open(build_request(url, token), timeout=30) as r:
                return r.status, {k.lower(): v for k, v in r.headers.items()}, r.read()
        except urllib.error.HTTPError as e:  # 3xx (not followed), 4xx, 5xx
            return e.code, {k.lower(): v for k, v in e.headers.items()}, b""
        except Exception as e:  # network, TLS, timeout: the class name only
            raise CheckError("network error (%s) calling the API" % type(e).__name__) from None
    return http_get


def next_link(headers, base):
    """The rel="next" URL, or None. A next link to another host is refused."""
    link = headers.get("link")
    if not link:
        return None
    m = NEXT_RE.search(link)
    if not m:
        return None
    nxt = urllib.parse.urlsplit(m.group(1))
    b = urllib.parse.urlsplit(base)
    if nxt.scheme != "https" or nxt.hostname != b.hostname or (nxt.port or 443) != (b.port or 443) or nxt.username:
        raise CheckError("refused: a Link next page points to another host than --api-url")
    return m.group(1)


def get_json_pages(http_get, base, path, what):
    """All pages of a GET returning a JSON array. Anything unexpected is CheckError."""
    url = base + path
    items = []
    for _ in range(MAX_PAGES):
        status, headers, body = http_get(url)
        if 300 <= status < 400:
            raise CheckError("refused a redirect (HTTP %d) on %s" % (status, what))
        if status != 200:  # MUT:status
            hint = " (the token lacks permission, or cannot see it)" if status in (401, 403, 404) else ""
            raise CheckError("HTTP %d on %s%s" % (status, what, hint))
        try:
            page = json.loads(body.decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            raise CheckError("malformed JSON from %s" % what) from None
        if not isinstance(page, list):
            raise CheckError("unexpected answer from %s: not a JSON array" % what)
        items.extend(page)
        url = next_link(headers, base)  # MUT:page
        if url is None:
            return items
    raise CheckError("more than %d pages on %s" % (MAX_PAGES, what))


# ---------------------------------------------------------------- comparison

def values_equal(expected, actual):
    """expected: str | list[str] | None; actual: str | list[str] | None (None = unset)."""
    if expected is None or actual is None:
        return expected is None and actual is None
    if isinstance(expected, list) or isinstance(actual, list):
        if not (isinstance(expected, list) and isinstance(actual, list)):
            return False
        return set(expected) == set(actual)  # multi_select is a set: order does not matter
    return expected == actual  # MUT:compare


def storage_problem(key, value):
    """Why GitHub cannot store this expected key/value, or None."""
    if not KEY_RE.fullmatch(key):
        return "key must be 1-75 characters of a-z A-Z 0-9 _ - $ #"
    vals = [] if value is None else (value if isinstance(value, list) else [value])
    for v in vals:
        if v == "":
            return "empty value (use null to unset)"
        if not VALUE_RE.fullmatch(v):
            return "value must be 1-75 printable ASCII characters, no double quote"
    return None


def fmt(v):
    return "(unset)" if v is None else (json.dumps(sorted(v)) if isinstance(v, list) else json.dumps(v))


# ---------------------------------------------------------------- input

def load_expectation(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        raise CheckError("cannot read --expect file as JSON") from None
    if not isinstance(data, dict) or not data:
        raise CheckError("--expect must be a non-empty JSON object {repo: {key: value}}")
    for repo, tags in data.items():
        if not isinstance(tags, dict) or not tags:
            raise CheckError("--expect: repository %r needs a non-empty object of keys" % repo)
        for key, v in tags.items():
            ok = v is None or isinstance(v, str) or (
                isinstance(v, list) and v and all(isinstance(x, str) for x in v))
            if not ok:
                raise CheckError("--expect: %s/%s must be a string, a non-empty list of strings, or null" % (repo, key))
    return data


# ---------------------------------------------------------------- the check

def fetch(http_get, base, org):
    enc = urllib.parse.quote(org, safe="")
    schema = get_json_pages(http_get, base, "/orgs/%s/properties/schema" % enc, "GET properties/schema")
    values = get_json_pages(http_get, base, "/orgs/%s/properties/values?per_page=100" % enc, "GET properties/values")
    repos = get_json_pages(http_get, base, "/orgs/%s/repos?per_page=100&type=all" % enc, "GET repos")
    defs = {}
    for d in schema:
        if not isinstance(d, dict) or not isinstance(d.get("property_name"), str):
            raise CheckError("malformed answer from properties/schema")
        defs[d["property_name"].lower()] = d["property_name"]
    tags = {}  # lower repo name -> {lower key: (key as spelled, value)}
    for item in values:
        if not isinstance(item, dict) or not isinstance(item.get("repository_name"), str) \
                or not isinstance(item.get("properties", []), list):
            raise CheckError("malformed answer from properties/values")
        cur = {}
        for p in item.get("properties", []):
            if not isinstance(p, dict) or not isinstance(p.get("property_name"), str):
                raise CheckError("malformed answer from properties/values")
            v = p.get("value")
            if v is not None and not isinstance(v, str) and not (
                    isinstance(v, list) and all(isinstance(x, str) for x in v)):
                raise CheckError("malformed answer from properties/values")
            if v is not None:
                cur[p["property_name"].lower()] = (p["property_name"], v)
        tags[item["repository_name"].lower()] = cur
    vis = {}
    for r in repos:
        if not isinstance(r, dict) or not isinstance(r.get("name"), str):
            raise CheckError("malformed answer from repos")
        vis[r["name"].lower()] = r.get("visibility") or ("private" if r.get("private") else "public")
    return defs, tags, vis


def run_check(http_get, base, org, expect):
    """-> result dict. expect None = report mode."""
    defs, tags, vis = fetch(http_get, base, org)
    rows, warnings = [], []
    if expect is None:
        repos = sorted(r for r in tags if tags[r])
        for r in repos:
            for _, (k, v) in sorted(tags[r].items()):
                rows.append({"repo": r, "key": k, "verdict": "PRESENT", "actual": v})
        checked_repos = len(repos)
        keys_checked = len(rows)
        names = {r: r for r in repos}
    else:
        names = {r: r for r in expect}
        keys_checked = 0
        for repo, wanted in expect.items():
            rl = repo.lower()
            for key, exp in wanted.items():
                keys_checked += 1
                row = {"repo": repo, "key": key, "expected": exp}
                prob = storage_problem(key, exp)
                if prob:
                    row.update(verdict="CANNOT STORE", detail=prob)
                elif rl not in vis:
                    row.update(verdict="REPO NOT FOUND",
                               detail="no such repository, or the token cannot see it")
                elif key.lower() not in defs and exp is None:
                    row.update(verdict="OK", actual=None)  # no definition, so no repository can carry it
                elif key.lower() not in defs:
                    row.update(verdict="NOT DEFINED", detail="the organization has no definition for this key")
                else:
                    have = tags.get(rl, {}).get(key.lower())
                    act = None if have is None else have[1]
                    row["actual"] = act
                    if values_equal(exp, act):
                        row["verdict"] = "OK"
                    elif act is None:
                        row["verdict"] = "MISSING"
                    else:
                        row["verdict"] = "DIFFERENT"
                rows.append(row)
        checked_repos = len(expect)
    for r in sorted(names):
        rl = r.lower()
        has_tags = bool(tags.get(rl)) or (expect is not None and any(
            v is not None for v in expect.get(r, {}).values()))
        if vis.get(rl) == "public" and has_tags:
            warnings.append("repository %s is PUBLIC: anyone can read its tags" % r)
    bad = [r for r in rows if r["verdict"] not in ("OK", "PRESENT")]
    return {"org": org, "mode": "report" if expect is None else "expect",
            "repos_checked": checked_repos, "repos_visible": len(vis), "keys_checked": keys_checked, "keys_defined": len(defs),
            "differences": len(bad), "rows": rows, "warnings": warnings,
            "exit": 1 if bad else 0}


def render(res):
    out = []
    for r in res["rows"]:
        v = r["verdict"]
        if v == "OK":
            out.append("OK             %s  %s = %s" % (r["repo"], r["key"], fmt(r["actual"])))
        elif v == "PRESENT":
            out.append("TAG            %s  %s = %s" % (r["repo"], r["key"], fmt(r["actual"])))
        elif v in ("MISSING", "DIFFERENT"):
            out.append("%-14s %s  %s: expected %s, actual %s" % (v, r["repo"], r["key"], fmt(r["expected"]), fmt(r["actual"])))
        else:
            out.append("%-14s %s  %s: %s" % (v, r["repo"], r["key"], r["detail"]))
    for w in res["warnings"]:
        out.append("WARNING: " + w)
    out.append("checked %d repositories, %d keys: %d as expected, %d not" % (
        res["repos_checked"], res["keys_checked"], res["keys_checked"] - res["differences"], res["differences"])
        if res["mode"] == "expect" else
        "listed %d tags on %d repositories, of %d the token can see; %d keys defined in the organization" % (
            res["keys_checked"], res["repos_checked"], res["repos_visible"], res["keys_defined"]))
    return "\n".join(out)


# ---------------------------------------------------------------- main

def get_token():
    t = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if not t:
        raise CheckError("no token: set GH_TOKEN or GITHUB_TOKEN in the environment")
    return t


def main(argv=None, http_get=None, env_token=None):
    ap = argparse.ArgumentParser(description="Read-only check of the key=value tags repositories carry on GitHub.")
    ap.add_argument("--org", required=True)
    ap.add_argument("--expect", metavar="FILE")
    ap.add_argument("--report", action="store_true", help="only list the tags, compare nothing")
    ap.add_argument("--api-url", default=DEFAULT_API)
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)
    token = env_token
    try:
        if bool(a.expect) == bool(a.report):
            raise CheckError("give exactly one of --expect FILE or --report")
        if not ORG_RE.fullmatch(a.org):
            raise CheckError("--org is not a valid organization name")
        u = urllib.parse.urlsplit(a.api_url)
        if u.scheme != "https" or not u.hostname or u.username or u.query or u.fragment:
            raise CheckError("--api-url must be an https URL without credentials")
        base = a.api_url.rstrip("/")
        expect = load_expectation(a.expect) if a.expect else None
        if http_get is None:
            token = get_token()
            http_get = make_http_get(token)
        res = run_check(http_get, base, a.org, expect)
        text = json.dumps(res, indent=2, sort_keys=True) if a.json else render(res)
        print(text)
        return res["exit"]
    except CheckError as e:
        print("could not check: %s" % e, file=sys.stderr)
        return 2
    except Exception as e:  # never show a traceback: it could carry request headers
        print("could not check: internal error (%s)" % type(e).__name__, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())

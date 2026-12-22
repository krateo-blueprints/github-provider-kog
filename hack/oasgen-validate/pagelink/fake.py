#!/usr/bin/env python3
"""Fake GitHub pulls API for the pagelink layer (no real GitHub, stdlib only).

What it models is GitHub's pagination signal on GET /repos/{o}/{r}/pulls, nothing else:
  - the listing is newest first (number descending), per_page defaults to 30 and is clamped to 100;
  - when the whole result fits on ONE page the response carries NO Link header at all;
  - on a multi-page result, every page before the last carries  Link: <...page=N+1>; rel="next", <...page=LAST>; rel="last"
    and every page after the first carries  Link: <...page=N-1>; rel="prev", <...page=1>; rel="first"
    (a middle page carries all four relations). The last page therefore has NO rel="next".

The dataset is chosen by the REPOSITORY NAME, so each test case owns its data and its counts, and no mode switch is needed:
  repo name starting "single"  3 open PRs,   heads pl/s1..pl/s3,     numbers 1..3     -> one page, no Link header
  repo name starting "multi"   105 open PRs, heads pl/m001..pl/m105, numbers 1..105   -> page 1 = 105..6, page 2 = 5..1
  any other repo               empty list.
Every PR is based on main, titled "title-<head>", body "throwaway", so a CR that sets the same values has no drift.

POST /repos/{o}/{r}/pulls stores a new PR (next number) and answers 201; a second open PR with the same head and base is a 422,
as on GitHub. GET by number and PATCH behave like GitHub.

Request log, one line on stdout, flushed:
  <ISO-UTC-ms>Z <METHOD> <path?query> <status> auth=<yes|no> [link=<none|next+last|prev+first|all4>] [head=<ref from the POST body>]
link= is only on a listing response and says what the fake SENT, so the harness can prove the signal it relies on really was
on the wire. The Authorization VALUE is never logged. GET /_marker/<name> logs a marker line.

Response shapes follow hack/oasgen-validate/f901/fake.py (head/base are objects; the RD responseTransform flattens them).
"""
import json, threading, datetime, re, math
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

LOCK = threading.RLock()
PRS = {}        # (owner, repo) -> list of pull dicts
NEXT = {}       # (owner, repo) -> next number
ERR404 = {"message": "Not Found", "documentation_url": "https://docs.github.com/rest"}


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def repo_obj(o, r):
    return {"name": r, "full_name": "%s/%s" % (o, r), "owner": {"login": o}}


def make_pull(o, r, n, head, base, title, body):
    ts = now()
    return {
        "url": "http://fake/repos/%s/%s/pulls/%d" % (o, r, n),
        "id": 900000 + n, "node_id": "PR_fake%d" % n,
        "html_url": "https://github.example/%s/%s/pull/%d" % (o, r, n),
        "number": n, "state": "open", "title": title, "body": body,
        "draft": False, "maintainer_can_modify": False,
        "merged": False, "merged_at": None, "closed_at": None,
        "created_at": ts, "updated_at": ts, "user": {"login": "fake-user"},
        "head": {"ref": head, "label": "%s:%s" % (o, head), "sha": "a" * 40, "repo": repo_obj(o, r)},
        "base": {"ref": base, "label": "%s:%s" % (o, base), "sha": "b" * 40, "repo": repo_obj(o, r)},
    }


def dataset(o, r):
    """Seed on first use; caller holds LOCK."""
    key = (o, r)
    if key not in PRS:
        lst = []
        if r.startswith("single"):
            lst = [make_pull(o, r, i, "pl/s%d" % i, "main", "title-pl/s%d" % i, "throwaway") for i in range(1, 4)]
        elif r.startswith("multi"):
            lst = [make_pull(o, r, i, "pl/m%03d" % i, "main", "title-pl/m%03d" % i, "throwaway") for i in range(1, 106)]
        PRS[key] = lst
        NEXT[key] = len(lst) + 1
    return PRS[key]


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def line(self, status, extra=""):
        auth = "yes" if self.headers.get("Authorization") else "no"
        with LOCK:
            print("%s %s %s %s auth=%s%s" % (now(), self.command, self.path, status, auth, extra), flush=True)

    def send(self, code, obj, extra="", headers=None):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
        self.line(code, extra)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            return json.loads(raw or b"{}")
        except ValueError:
            return {}

    def route(self):
        u = urlsplit(self.path)
        return u.path, parse_qs(u.query)

    def do_GET(self):
        path, q = self.route()
        m = re.match(r"^/_marker/([A-Za-z0-9_.-]+)$", path)
        if m:
            return self.send(200, {"marker": m.group(1)})
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls$", path)
        if m:
            o, r = m.groups()
            with LOCK:
                items = list(dataset(o, r))
            st = (q.get("state") or ["open"])[0]
            if st in ("open", "closed"):
                items = [p for p in items if p["state"] == st]
            items.sort(key=lambda p: p["number"], reverse=True)   # GitHub default: newest first
            pp = max(1, min(100, int((q.get("per_page") or ["30"])[0])))
            pg = max(1, int((q.get("page") or ["1"])[0]))
            last = max(1, int(math.ceil(len(items) / float(pp))))
            base = "http://%s%s" % (self.headers.get("Host", "fake"), path)

            def url(n):
                return "%s?state=%s&per_page=%d&page=%d" % (base, st, pp, n)
            rels = []
            if last > 1:     # GitHub omits the Link header ENTIRELY for a one-page result
                if pg < last:
                    rels += [("next", pg + 1), ("last", last)]
                if pg > 1:
                    rels += [("prev", pg - 1), ("first", 1)]
            hdrs = {}
            if rels:
                hdrs["Link"] = ", ".join('<%s>; rel="%s"' % (url(n), rel) for rel, n in rels)
            names = {r_ for r_, _ in rels}
            kind = ("all4" if len(names) == 4 else "next+last" if "next" in names else "prev+first" if names else "none")
            return self.send(200, items[(pg - 1) * pp: pg * pp], " link=%s" % kind, hdrs)
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls/(\d+)$", path)
        if m:
            o, r, n = m.group(1), m.group(2), int(m.group(3))
            with LOCK:
                for p in dataset(o, r):
                    if p["number"] == n:
                        return self.send(200, p)
            return self.send(404, ERR404)
        self.send(404, ERR404)

    def do_POST(self):
        path, _ = self.route()
        b = self.body()
        hx = " head=%s" % b.get("head", "") if isinstance(b, dict) else ""
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls$", path)
        if not m:
            return self.send(404, ERR404, hx)
        o, r = m.groups()
        if not b.get("head") or not b.get("base"):
            return self.send(422, {"message": "Validation Failed"}, hx)
        with LOCK:
            lst = dataset(o, r)
            hb = str(b["head"]).split(":", 1)[-1]
            if any(p["state"] == "open" and p["head"]["ref"] == hb and p["base"]["ref"] == b["base"] for p in lst):
                pull = None
            else:
                n = NEXT[(o, r)]; NEXT[(o, r)] = n + 1
                pull = make_pull(o, r, n, hb, str(b["base"]), b.get("title", ""), b.get("body", ""))
                lst.append(pull)
        if pull is None:
            return self.send(422, {"message": "Validation Failed", "errors": [{"message": "A pull request already exists for %s:%s." % (o, hb)}]}, hx)
        self.send(201, pull, hx)

    def do_PATCH(self):
        path, _ = self.route()
        b = self.body()
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls/(\d+)$", path)
        if not m:
            return self.send(404, ERR404)
        o, r, n = m.group(1), m.group(2), int(m.group(3))
        with LOCK:
            for p in dataset(o, r):
                if p["number"] == n:
                    for k in ("title", "body"):
                        if k in b:
                            p[k] = b[k]
                    if "base" in b:
                        p["base"]["ref"] = b["base"]; p["base"]["label"] = "%s:%s" % (o, b["base"])
                    p["updated_at"] = now()
                    return self.send(200, p)
        self.send(404, ERR404)

    def do_PUT(self): self.send(404, ERR404)
    def do_DELETE(self): self.send(404, ERR404)


if __name__ == "__main__":
    ThreadingHTTPServer.daemon_threads = True
    print("%s fake github listening on :8080" % now(), flush=True)
    ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()

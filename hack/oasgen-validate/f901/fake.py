#!/usr/bin/env python3
"""Fake GitHub pulls API for oasgen-provider #901 (no real GitHub, stdlib only).

Mode is read from /tmp/mode on EVERY request (default drop-nocommit):
  drop-nocommit  POST .../pulls: read the whole body, close the socket with NO response, store nothing.
  drop-commit    POST .../pulls: store the PR (next number, from 1) THEN close the socket with no response.
  healthy        POST stores and answers 201; everything else as below.
In every mode GET listing / GET by number / PATCH behave like GitHub (only the POST differs), so a PR
stored by drop-commit is visible to later listings.

Request log, one line on stdout, flushed:
  <ISO-UTC-ms>Z <METHOD> <path?query> <status|DROPPED> auth=<yes|no> [head=<ref from the POST body>]
The Authorization VALUE is never logged. GET /_marker/<name> logs a marker line (the harness uses it to
cut the log into time segments without clock skew).

Response shapes come from chart/assets/pullrequest.yaml and chart/templates/rd-pullrequest.yaml (origin/main):
  fields the RD/OAS read: number, id, node_id, html_url, state, title, head, base, merged, merged_at
  (head/base are OBJECTS here; the RD responseTransform flattens them to head.ref / base.ref, or head.label
  when head.repo.full_name != base.repo.full_name; the transform reads .head.repo.full_name and .base.repo.full_name,
  so repo.full_name is present and equal on both sides: same-repo PR -> head becomes the bare branch).
  Fields ADDED beyond the OAS (GitHub-shaped, harmless): body, url, draft, created_at, updated_at, closed_at,
  user{login}, head/base {label, sha, repo{name, full_name, owner{login}}}, maintainer_can_modify.
  body/draft/maintainer_can_modify/title/base echo the create body: the update verb compares {title, body, base}
  (compareScope updatable), so the echo must round-trip or the CR would drift.
findby: GET /repos/{o}/{r}/pulls?state=open&per_page=100&page=N, newest first, short page ends the walk.
"""
import json, os, socket, sys, threading, datetime, re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

LOCK = threading.RLock()   # re-entrant: send() -> line() takes LOCK while GET-by-number/PATCH already hold it (an earlier non-re-entrant lock deadlocked here)
PRS = {}        # (owner, repo) -> list of pull dicts (creation order)
NEXT = {}       # (owner, repo) -> next number
ERR404 = {"message": "Not Found", "documentation_url": "https://docs.github.com/rest"}


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def mode():
    try:
        with open("/tmp/mode") as f:
            m = f.read().strip()
        return m or "drop-nocommit"
    except OSError:
        return "drop-nocommit"


def repo_obj(o, r):
    return {"name": r, "full_name": "%s/%s" % (o, r), "owner": {"login": o}}


def make_pull(o, r, n, b):
    ts = now()
    head = str(b.get("head", ""))
    hb = head.split(":", 1)[1] if ":" in head else head
    ho = head.split(":", 1)[0] if ":" in head else o
    base = str(b.get("base", "main"))
    base_url = "https://github.example/%s/%s" % (o, r)
    return {
        "url": "http://fake/repos/%s/%s/pulls/%d" % (o, r, n),
        "id": 900000 + n, "node_id": "PR_fake%d" % n,
        "html_url": "%s/pull/%d" % (base_url, n),
        "number": n, "state": "open", "title": b.get("title", ""), "body": b.get("body", ""),
        "draft": bool(b.get("draft", False)), "maintainer_can_modify": False,
        "merged": False, "merged_at": None, "closed_at": None,
        "created_at": ts, "updated_at": ts, "user": {"login": "fake-user"},
        "head": {"ref": hb, "label": "%s:%s" % (ho, hb), "sha": "a" * 40, "repo": repo_obj(o, r)},
        "base": {"ref": base, "label": "%s:%s" % (o, base), "sha": "b" * 40, "repo": repo_obj(o, r)},
    }


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def line(self, status, extra=""):
        auth = "yes" if self.headers.get("Authorization") else "no"
        with LOCK:
            print("%s %s %s %s auth=%s%s" % (now(), self.command, self.path, status, auth, extra), flush=True)

    def send(self, code, obj, extra=""):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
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

    def drop(self, extra):
        self.close_connection = True
        self.line("DROPPED", extra)
        try:
            self.connection.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass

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
                items = list(PRS.get((o, r), []))
            st = (q.get("state") or ["open"])[0]
            if st == "open":
                items = [p for p in items if p["state"] == "open"]
            elif st == "closed":
                items = [p for p in items if p["state"] == "closed"]
            if q.get("head"):
                hv = q["head"][0]
                items = [p for p in items if (p["head"]["label"] == hv if ":" in hv else p["head"]["ref"] == hv)]
            if q.get("base"):
                items = [p for p in items if p["base"]["ref"] == q["base"][0]]
            items.sort(key=lambda p: p["number"], reverse=True)   # GitHub default: newest first
            pp = int((q.get("per_page") or ["30"])[0]); pg = int((q.get("page") or ["1"])[0])
            return self.send(200, items[(pg - 1) * pp: pg * pp])
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls/(\d+)$", path)
        if m:
            o, r, n = m.group(1), m.group(2), int(m.group(3))
            with LOCK:
                for p in PRS.get((o, r), []):
                    if p["number"] == n:
                        return self.send(200, p)
            return self.send(404, ERR404)
        self.send(404, ERR404)

    def do_POST(self):
        path, _ = self.route()
        b = self.body()                       # always read the full body first
        hx = " head=%s" % b.get("head", "") if isinstance(b, dict) else ""
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls$", path)
        if not m:
            return self.send(404, ERR404, hx)
        o, r = m.groups(); md = mode()
        if md == "drop-nocommit":
            return self.drop(hx + " mode=%s" % md)
        if not b.get("head") or not b.get("base"):
            return self.send(422, {"message": "Validation Failed"}, hx)
        with LOCK:
            lst = PRS.setdefault((o, r), [])
            hb = str(b["head"]).split(":", 1)[-1]
            if any(p["state"] == "open" and p["head"]["ref"] == hb and p["base"]["ref"] == b["base"] for p in lst):
                dup = True
            else:
                dup = False
                n = NEXT.get((o, r), 1); NEXT[(o, r)] = n + 1
                pull = make_pull(o, r, n, b); lst.append(pull)
        if dup:
            return self.send(422, {"message": "Validation Failed", "errors": [{"message": "A pull request already exists for %s:%s." % (o, hb)}]}, hx)
        if md == "drop-commit":
            return self.drop(hx + " mode=%s stored=#%d" % (md, n))
        self.send(201, pull, hx + " mode=%s stored=#%d" % (md, n))

    def do_PATCH(self):
        path, _ = self.route()
        b = self.body()
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls/(\d+)$", path)
        if not m:
            return self.send(404, ERR404)
        o, r, n = m.group(1), m.group(2), int(m.group(3))
        with LOCK:
            for p in PRS.get((o, r), []):
                if p["number"] == n:
                    for k in ("title", "body"):
                        if k in b: p[k] = b[k]
                    if b.get("state") in ("open", "closed"): p["state"] = b["state"]
                    if "base" in b:
                        p["base"]["ref"] = b["base"]; p["base"]["label"] = "%s:%s" % (o, b["base"])
                    p["updated_at"] = now()
                    return self.send(200, p)
        self.send(404, ERR404)

    def do_PUT(self): self.send(404, ERR404)
    def do_DELETE(self): self.send(404, ERR404)


if __name__ == "__main__":
    ThreadingHTTPServer.daemon_threads = True
    print("%s fake github listening on :8080 mode=%s" % (now(), mode()), flush=True)
    ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()

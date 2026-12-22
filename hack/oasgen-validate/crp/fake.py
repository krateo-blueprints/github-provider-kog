#!/usr/bin/env python3
"""Fake GitHub for the crp layer (no real GitHub, standard library only).

It models only what the layer needs, per REPOSITORY NAME, with an admin endpoint to switch behaviour while it runs:

  POST /repos/{o}/{r}/keys          DeployKey create. 422 while the repo is in mode "refuse", else 201 with a key (own id).
  GET  /repos/{o}/{r}/keys/{id}     200 with the stored key, 404 otherwise.
  DELETE /repos/{o}/{r}/keys/{id}   204 | 404.
  GET  /repos/{o}/{r}/pulls         PullRequest findby listing: always an empty list (nothing is ever adopted), or 500 while the
                                    repo has list500 set. No Link header (one page, and the chart declares absentMeans lastPage).
  POST /repos/{o}/{r}/pulls         PullRequest create: 422 in mode "refuse", else 201 with a pull.
  GET  /repos/{o}/{r}/pulls/{n}     200 | 404.
  GET  /__admin?repo=R&mode=refuse|accept      switch the create behaviour of repo R
  GET  /__admin?repo=R&list500=1|0             switch the PullRequest listing of repo R to 500 / back to 200
  GET  /_marker/<name>              logs a marker line.

The initial mode of a repo comes from its name: a name starting "refuse-" refuses every create, anything else accepts. The admin
endpoint is a GET so a busybox wget can drive it; it is reached only by `kubectl exec` inside the runner's own cluster.

Log, one stdout line per request, flushed, written AFTER the reply status is known and BEFORE the body is sent:
  <ISO-UTC-ms>Z <METHOD> <path?query> <status> [note]
The Authorization value is never read or logged.
"""
import datetime, json, re, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

LOCK = threading.RLock()
MODE = {}        # repo -> "refuse" | "accept" (explicit switches)
LIST500 = set()  # repos whose PullRequest listing answers 500
KEYS = {}        # (o, r, id) -> doc
PULLS = {}       # (o, r, n) -> doc
NEXT = {"id": 7000}
ERR404 = {"message": "Not Found", "documentation_url": "https://docs.github.com/rest"}


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def mode_of(repo):
    return MODE.get(repo) or ("refuse" if repo.startswith("refuse-") else "accept")


def next_id():
    NEXT["id"] += 1
    return NEXT["id"]


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, code, obj=None, note=""):
        data = json.dumps(obj).encode() if obj is not None else b""
        with LOCK:
            print("%s %s %s %d%s" % (now(), self.command, self.path, code, (" " + note) if note else ""), flush=True)
        self.send_response(code)
        if obj is not None:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            b = json.loads(raw or b"{}")
        except ValueError:
            b = {}
        return b if isinstance(b, dict) else {}

    def do_GET(self):
        u = urlsplit(self.path)
        path, q = u.path, parse_qs(u.query)
        m = re.match(r"^/_marker/([A-Za-z0-9_.-]+)$", path)
        if m:
            return self.send(200, {"marker": m.group(1)})
        if path == "/__admin":
            repo = (q.get("repo") or [""])[0]
            if not repo:
                return self.send(400, {"message": "repo required"})
            with LOCK:
                if "mode" in q:
                    if q["mode"][0] not in ("refuse", "accept"):
                        return self.send(400, {"message": "bad mode"})
                    MODE[repo] = q["mode"][0]
                if "list500" in q:
                    (LIST500.add if q["list500"][0] == "1" else LIST500.discard)(repo)
                state = {"repo": repo, "mode": mode_of(repo), "list500": repo in LIST500}
            return self.send(200, state, "admin")
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls$", path)
        if m:
            o, r = m.groups()
            with LOCK:
                down = r in LIST500
            if down:
                return self.send(500, {"message": "Server Error"}, "list500")
            return self.send(200, [])
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls/(\d+)$", path)
        if m:
            with LOCK:
                p = PULLS.get((m.group(1), m.group(2), int(m.group(3))))
            return self.send(200, p) if p else self.send(404, ERR404)
        m = re.match(r"^/repos/([^/]+)/([^/]+)/keys/(\d+)$", path)
        if m:
            with LOCK:
                k = KEYS.get((m.group(1), m.group(2), int(m.group(3))))
            return self.send(200, k) if k else self.send(404, ERR404)
        self.send(404, ERR404, "UNHANDLED")

    def do_POST(self):
        path = urlsplit(self.path).path
        b = self.body()
        m = re.match(r"^/repos/([^/]+)/([^/]+)/keys$", path)
        if m:
            o, r = m.groups()
            with LOCK:
                if mode_of(r) == "refuse":
                    return self.send(422, {"message": "Validation Failed", "status": "422",
                                           "errors": [{"resource": "PublicKey", "code": "custom", "field": "key",
                                                       "message": "key is invalid"}]}, "refused")
                kid = next_id()
                doc = {"id": kid, "key": b.get("key", ""), "url": "http://fake/repos/%s/%s/keys/%d" % (o, r, kid),
                       "title": b.get("title") or "fake-title", "verified": True, "created_at": now(),
                       "read_only": bool(b.get("read_only", True))}
                KEYS[(o, r, kid)] = doc
            return self.send(201, doc, "created")
        m = re.match(r"^/repos/([^/]+)/([^/]+)/pulls$", path)
        if m:
            o, r = m.groups()
            with LOCK:
                if mode_of(r) == "refuse":
                    return self.send(422, {"message": "Validation Failed", "status": "422"}, "refused")
                n = next_id()
                ts = now()
                head, base = str(b.get("head", "")).split(":", 1)[-1], str(b.get("base", ""))
                doc = {"url": "http://fake/repos/%s/%s/pulls/%d" % (o, r, n), "id": 900000 + n, "number": n,
                       "html_url": "https://github.example/%s/%s/pull/%d" % (o, r, n), "state": "open",
                       "title": b.get("title", ""), "body": b.get("body", ""), "merged": False, "merged_at": None,
                       "head": {"ref": head, "label": "%s:%s" % (o, head), "repo": {"full_name": "%s/%s" % (o, r)}},
                       "base": {"ref": base, "label": "%s:%s" % (o, base), "repo": {"full_name": "%s/%s" % (o, r)}},
                       "created_at": ts, "updated_at": ts}
                PULLS[(o, r, n)] = doc
            return self.send(201, doc, "created")
        self.send(404, ERR404, "UNHANDLED")

    def do_DELETE(self):
        m = re.match(r"^/repos/([^/]+)/([^/]+)/keys/(\d+)$", urlsplit(self.path).path)
        if m:
            with LOCK:
                gone = KEYS.pop((m.group(1), m.group(2), int(m.group(3))), None)
            return self.send(204) if gone else self.send(404, ERR404)
        self.send(404, ERR404, "UNHANDLED")

    def do_PATCH(self):
        self.body()
        self.send(404, ERR404, "UNHANDLED")

    do_PUT = do_PATCH


if __name__ == "__main__":
    ThreadingHTTPServer.daemon_threads = True
    print("%s fake github listening on :8080" % now(), flush=True)
    ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()

#!/usr/bin/env python3
"""Fake GitHub for GET /orgs/{org} (stdlib only, no real GitHub).

Log: one JSON object per line on stdout, {"t": epoch seconds, "m": method, "p": path, "s": status}. The Authorization header is
never logged. Port from env PORT (default 8080).

Routes:
  GET /orgs/<name>     200 with the organization when <name> is known (not case sensitive, like GitHub); 404 {"message":"Not Found"}
                       when it is not; 500 while the name is set to fail. The body carries more fields than the kind reads.
  Control (a GET, not a GitHub route):
    /_marker/<label>                 logged only; the run slices the log between two markers
    /_set/<name>/<login>/<id>        the name now belongs to the organization with this id, written <login> by the vendor
    /_del/<name>                     the name is gone (404)
    /_fail/<name>, /_ok/<name>       answer 500 for this name, or stop doing so
Any other method, on any path: 405, logged. Any other GET: 404. The kind under test must never make either happen.
"""
import json, os, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

LOCK = threading.RLock()
ORGS = {}     # lower-case name -> (login, id)
FAILING = set()


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, code, obj):
        raw = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)
        with LOCK:
            print(json.dumps({"t": round(time.time(), 3), "m": self.command, "p": self.path, "s": code}), flush=True)

    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n:
            self.rfile.read(n)
        seg = urlsplit(self.path).path.strip("/").split("/")
        if self.command != "GET":
            return self.send(405, {"message": "Method Not Allowed"})
        with LOCK:
            if seg[0] == "_marker":
                return self.send(200, {})
            if seg[0] == "_set" and len(seg) == 4:
                ORGS[seg[1].lower()] = (seg[2], int(seg[3]))
                return self.send(200, {})
            if seg[0] == "_del" and len(seg) == 2:
                ORGS.pop(seg[1].lower(), None)
                return self.send(200, {})
            if seg[0] == "_fail" and len(seg) == 2:
                FAILING.add(seg[1].lower())
                return self.send(200, {})
            if seg[0] == "_ok" and len(seg) == 2:
                FAILING.discard(seg[1].lower())
                return self.send(200, {})
            if seg[0] == "orgs" and len(seg) == 2:
                name = seg[1].lower()
                if name in FAILING:
                    return self.send(500, {"message": "Server Error"})
                if name in ORGS:
                    login, oid = ORGS[name]
                    return self.send(200, {"login": login, "id": oid, "node_id": "O_fake", "type": "Organization",
                                           "name": "A fake organization", "public_repos": 3, "has_organization_projects": True})
            return self.send(404, {"message": "Not Found", "documentation_url": "https://docs.github.com/rest/orgs/orgs#get-an-organization"})

    do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any


ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()

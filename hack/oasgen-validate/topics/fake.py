#!/usr/bin/env python3
"""Fake GitHub for repository topics (stdlib only, no real GitHub).

Log: one JSON object per line on stdout, {"t": epoch seconds, "m": method, "p": path, "s": status, "body": request body
(parsed JSON, or the raw string), "resp": response body (parsed)}. The Authorization header is never logged.
Port from env PORT (default 8080).

Routes (owner probe-owner, any repo name; every repo exists, with no topics until a PUT):
  GET /repos/probe-owner/<repo>/topics   200 {"names": [...]}. An existing repository with no topics is 200 {"names": []}, never 404.
  PUT /repos/probe-owner/<repo>/topics   body {"names": [...]} REPLACES the whole set. `names` must be present and a list of strings
                                         (else 422). Like GitHub: every name is lowercased, duplicates are dropped (first one kept),
                                         and 422 Validation Failed for more than 20 names or a name that is not
                                         ^[a-z0-9][a-z0-9-]{0,49}$ (an underscore, a leading hyphen, more than 50 characters).
  Control (a GET, not a GitHub route):
    /_marker/<name>                      logged only; the run slices the log between two markers
    /_state/<repo>                       the stored set, as JSON, in the order the vendor returns it
    /_oob/remove/<repo>/<topic>          removes one topic out of band (a change made on GitHub, not by the controller)
    /_oob/clear/<repo>                   removes every topic out of band
Anything else: 404 with UNHANDLED.

THE ORDER IS THE VENDOR'S, NOT THE REQUEST'S. The names are returned REVERSE-SORTED, whatever order was sent: GitHub chooses the
order of the names it returns (measured against GitHub on a throwaway repository, 2026-12-20: it is neither the PUT order nor always
alphabetical), so a client that compares positionally sees a difference that is not one. Reverse-sorted differs from the order the
run sends (and from the alphabetical order), which is what lets the log prove that the order differed.
"""
import json, os, re, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

LOCK = threading.RLock()
STORE = {}  # repo -> set of names
NAME = re.compile(r"^[a-z0-9][a-z0-9-]{0,49}$")


def vendor_order(names):
    return sorted(names, reverse=True)


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, code, obj, body):
        raw = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)
        with LOCK:
            print(json.dumps({"t": round(time.time(), 3), "m": self.command, "p": self.path, "s": code, "body": body, "resp": obj}), flush=True)

    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n).decode() if n else ""
        try:
            body = json.loads(raw) if raw else None
        except Exception:
            body = raw
        p = urlsplit(self.path).path
        seg = p.strip("/").split("/")
        m = self.command
        with LOCK:
            if m == "GET" and seg[0] == "_marker":
                return self.send(200, {}, body)
            if m == "GET" and seg[0] == "_state" and len(seg) == 2:
                return self.send(200, {"names": vendor_order(STORE.get(seg[1], set()))}, body)
            if m == "GET" and seg[:2] == ["_oob", "remove"] and len(seg) == 4:
                STORE.setdefault(seg[2], set()).discard(seg[3])
                return self.send(200, {"names": vendor_order(STORE[seg[2]])}, body)
            if m == "GET" and seg[:2] == ["_oob", "clear"] and len(seg) == 3:
                STORE[seg[2]] = set()
                return self.send(200, {"names": []}, body)
            if len(seg) == 4 and seg[0] == "repos" and seg[1] == "probe-owner" and seg[3] == "topics":
                repo = seg[2]
                if m == "GET":
                    return self.send(200, {"names": vendor_order(STORE.get(repo, set()))}, body)
                if m == "PUT":
                    names = body.get("names") if isinstance(body, dict) else None
                    if not isinstance(names, list) or not all(isinstance(x, str) for x in names):
                        return self.send(422, {"message": "Invalid request.\n\nFor 'properties/names', nil is not an array.", "documentation_url": "https://docs.github.com/rest/repos/repos#replace-all-repository-topics"}, body)
                    seen, out = set(), []
                    for x in names:
                        x = x.lower()
                        if x not in seen:
                            seen.add(x)
                            out.append(x)
                    if len(out) > 20 or not all(NAME.match(x) for x in out):
                        return self.send(422, {"message": "Validation Failed", "errors": [{"resource": "Repository", "field": "topics", "code": "invalid"}], "documentation_url": "https://docs.github.com/rest/repos/repos#replace-all-repository-topics"}, body)
                    STORE[repo] = set(out)
                    return self.send(200, {"names": vendor_order(STORE[repo])}, body)
            return self.send(404, {"message": "Not Found", "UNHANDLED": True}, body)

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any


ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()

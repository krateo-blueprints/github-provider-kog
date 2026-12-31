#!/usr/bin/env python3
"""Fake GitHub for GET /orgs/{org}/properties/schema (stdlib only, no real GitHub).

Log: one JSON object per line on stdout, {"t": epoch seconds, "m": method, "p": path with query, "s": status}. The Authorization
header is never logged. Port from env PORT (default 8080).

Routes:
  GET /orgs/<name>/properties/schema   200 with a BARE LIST of definitions, as GitHub answers; 404 for an unknown name, or what
                                       the failure mode says. The query is ignored, except after _pages: GitHub does not page this list.
  Control (a GET, not a GitHub route):
    /_marker/<label>                   logged only; the run slices the log between two markers
    /_set/<name>/<a,b,c | ->           the organization defines these properties, in this order; - for none
    /_pages/<name>/<size>              from now on this organization's list comes in pages of <size> (?page=N, a Link header while there
                                       is a next one), and every row holds whole numbers, one of them in a nested object. NOT what
                                       GitHub sends: it is there to test how the controller reads such rows
    /_fail/<name>/<mode>, /_ok/<name>  mode: 500, 404, forbidden (403, no rights), ratelimit (403, limit used up),
                                       endless (200 with a Link header that always names a next page)
Any other method, on any path: 405, logged. Any other GET: 404.
"""
import json, os, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

LOCK = threading.RLock()
ORGS = {}     # lower-case name -> list of property names
FAILING = {}  # lower-case name -> mode
PAGES = {}    # lower-case name -> rows on one page, for the organizations whose rows hold whole numbers


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, code, obj, headers=()):
        raw = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        for k, v in headers:
            self.send_header(k, v)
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
            if seg[0] == "_set" and len(seg) == 3:
                ORGS[seg[1].lower()] = [] if seg[2] == "-" else seg[2].split(",")
                return self.send(200, {})
            if seg[0] == "_pages" and len(seg) == 3:
                PAGES[seg[1].lower()] = int(seg[2])
                return self.send(200, {})
            if seg[0] == "_fail" and len(seg) == 3:
                FAILING[seg[1].lower()] = seg[2]
                return self.send(200, {})
            if seg[0] == "_ok" and len(seg) == 2:
                FAILING.pop(seg[1].lower(), None)
                return self.send(200, {})
            if seg[0] == "orgs" and len(seg) == 4 and seg[2:] == ["properties", "schema"]:
                name = seg[1].lower()
                mode = FAILING.get(name)
                if mode == "500":
                    return self.send(500, {"message": "Server Error"})
                if mode == "forbidden":
                    return self.send(403, {"message": "Resource not accessible by personal access token"},
                                     [("X-RateLimit-Remaining", "4999")])
                if mode == "ratelimit":
                    return self.send(403, {"message": "API rate limit exceeded"},
                                     [("X-RateLimit-Remaining", "0"), ("X-RateLimit-Reset", str(int(time.time()) + 60))])
                if mode != "404" and name in PAGES:
                    size, page = PAGES[name], int(parse_qs(urlsplit(self.path).query).get("page", ["1"])[0])
                    rows = [{"id": 1000 + i, "property_name": n, "value_type": "string", "required": False,
                             "source": {"id": 7, "position": i}} for i, n in enumerate(ORGS.get(name, []))]
                    more = page * size < len(rows)
                    return self.send(200, rows[(page - 1) * size:page * size],
                                     [("Link", '<http://fake.invalid/next>; rel="next"')] if more else [])
                if mode != "404" and name in ORGS:
                    link = [("Link", '<http://fake.invalid/next>; rel="next"')] if mode == "endless" else []
                    return self.send(200, [{"property_name": n, "value_type": "string", "required": False} for n in ORGS[name]], link)
            return self.send(404, {"message": "Not Found"})

    do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any


ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()

#!/usr/bin/env python3
"""Fake GitHub for Issue issue_field_values (stdlib only, no real GitHub).
Log line: <ISO-UTC-ms>Z <METHOD> <path?query> <status> body=<raw request body, newlines->space, or ->  (Authorization never logged).
Control: GET /_marker/<name>.  Port from env PORT (default 8080).
Routes (owner probe-owner, any repo name):
  POST  /repos/probe-owner/<repo>/issues        creates issue number 1 for that repo (a repeated POST creates number N+1) and stores the
                                               title/body/issue_field_values the body carried; 201 with the issue.
  GET   /repos/probe-owner/<repo>/issues/<n>    returns the stored issue.
  PATCH /repos/probe-owner/<repo>/issues/<n>    merges the keys the body carried (title, body, issue_field_values, state...), 200 with the issue.
Response shape of issue_field_values is chosen by the REPO NAME so each mode is attributable by path:
  repo contains "-omit-" : the key is NOT in the response at all (GitHub omits it for a repo without the feature)
  repo contains "-echo-" : the stored request value is echoed back verbatim, in REQUEST shape [{field_id, value}]
  anything else ("-gh-")  : GitHub's documented RESPONSE shape (issue-field-value): [{issue_field_id, issue_field_name, node_id,
                            data_type, value, ...}]. Scalars: value as stored. Array values: data_type multi_select, value null,
                            multi_select_options [{id,name,color}]. (An approximation of GitHub; the field NAMES are GitHub's.)
A POST/PATCH whose issue_field_values has an item whose value is not string | number | array-of-strings (object, boolean, null): 422 Validation Failed
(JSON message), nothing stored.
Anything else: 404 with UNHANDLED.
"""
import json, os, threading, datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit
LOCK = threading.RLock()
ISSUES = {}   # repo -> {number: dict}
def now(): return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"
def ifv_out(repo, ifv):
    if ifv is None or "-omit-" in repo: return None
    if "-echo-" in repo: return ifv
    out = []
    for it in ifv:
        if not isinstance(it, dict): continue
        v = it.get("value"); fid = it.get("field_id")
        d = {"issue_field_id": fid, "issue_field_name": "Field%s" % fid, "node_id": "IFT_%s" % fid}
        if isinstance(v, list):
            d.update(data_type="multi_select", value=None, multi_select_options=[{"id": i + 1, "name": str(n), "color": "gray"} for i, n in enumerate(v)])
        elif isinstance(v, (int, float)) and not isinstance(v, bool):
            d.update(data_type="number", value=v)
        else:
            d.update(data_type="text", value=v)
        out.append(d)
    return out
def issue(repo, n):
    s = ISSUES[repo][n]
    r = {"id": 7000 + n, "node_id": "I_%s_%d" % (repo, n), "number": n, "html_url": "https://github.example/probe-owner/%s/issues/%d" % (repo, n),
         "state": "open", "title": s.get("title"), "body": s.get("body"), "comments": 0, "labels": [], "assignees": [], "milestone": None}
    o = ifv_out(repo, s.get("issue_field_values"))
    if o is not None: r["issue_field_values"] = o
    return r
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def send(self, code, obj=None, body="-"):
        raw = b"" if obj is None else json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(raw))); self.end_headers()
        self.wfile.write(raw)
        with LOCK: print("%s %s %s %s body=%s" % (now(), self.command, self.path, code, body), flush=True)
    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0); b = self.rfile.read(n).decode() if n else ""
        body = b.replace("\n", " ") if b else "-"
        u = urlsplit(self.path); p = u.path; m = self.command; seg = p.strip("/").split("/")
        with LOCK:
            if p.startswith("/_marker/"): return self.send(200, {}, body)
            if len(seg) >= 4 and seg[0] == "repos" and seg[1] == "probe-owner" and seg[3] == "issues":
                repo = seg[2]; d = ISSUES.setdefault(repo, {})
                try: j = json.loads(b) if b else {}
                except Exception: j = {}
                def bad(j):  # GitHub rejects a value that is not string | number | array of strings
                    for it in (j.get("issue_field_values") or []):
                        v = it.get("value") if isinstance(it, dict) else None
                        ok = isinstance(v, str) or (isinstance(v, (int, float)) and not isinstance(v, bool)) or (isinstance(v, list) and all(isinstance(x, str) for x in v))
                        if not ok: return True
                    return False
                if m in ("POST", "PATCH") and isinstance(j, dict) and bad(j):
                    return self.send(422, {"message": "Validation Failed", "errors": [{"resource": "Issue", "field": "issue_field_values", "code": "invalid"}], "documentation_url": "https://docs.github.com/rest/issues/issues"}, body)
                if len(seg) == 4 and m == "POST":
                    k = len(d) + 1; d[k] = {key: j.get(key) for key in ("title", "body", "issue_field_values")}
                    return self.send(201, issue(repo, k), body)
                if len(seg) == 5 and seg[4].isdigit() and int(seg[4]) in d:
                    k = int(seg[4])
                    if m == "GET": return self.send(200, issue(repo, k), body)
                    if m == "PATCH":
                        for key in ("title", "body", "issue_field_values"):
                            if key in j: d[k][key] = j[key]
                        return self.send(200, issue(repo, k), body)
            return self.send(404, {"message": "Not Found", "UNHANDLED": True}, body)
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any
ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()

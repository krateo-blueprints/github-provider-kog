#!/usr/bin/env python3
"""A minimal fake of the one GitHub endpoint a BranchProtection touches, for hack/floor-runtime.sh.

  python3 hack/fake-github.py [port]          (stdlib only; default port 8080)

It answers like GitHub for /repos/{owner}/{repo}/branches/{branch}/protection:
  GET     404 until a PUT succeeded, then 200 with a protection document consistent with that PUT
  PUT     200 with that document when the body is a JSON object holding ALL FOUR members GitHub requires
          (required_status_checks, enforce_admins, required_pull_request_reviews, restrictions), `null`
          allowed; 422 for no body, a body that is not a JSON object, or a missing member
  DELETE  204 (so deleting the CR does not hang)
Anything else is 404 and is recorded too, so a controller that asks for a path this fake does not know
shows up instead of failing quietly.

Every request is RECORDED: method, path, whether a body was present (Content-Length > 0), the body bytes
(utf-8, replaced on error), the status answered. GET /__requests returns the record as JSON; that path is
this fake's own and is not part of GitHub's API. Each request is also logged to stdout as one line.
"""
import json
import re
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PROTECTION = re.compile(r"^/repos/([^/]+)/([^/]+)/branches/([^/]+)/protection$")
REQUIRED = ("required_status_checks", "enforce_admins", "required_pull_request_reviews", "restrictions")

LOCK = threading.Lock()
RECORD = []
PROTECTED = {}  # (owner, repo, branch) -> the body of the last accepted PUT


def document(owner, repo, branch, put):
    base = "https://api.github.com/repos/%s/%s/branches/%s/protection" % (owner, repo, branch)
    admins = put.get("enforce_admins")
    doc = {
        "url": base,
        # GitHub spells a boolean control {"url", "enabled"}; null (off) reads back as enabled false
        "enforce_admins": {"url": base + "/enforce_admins", "enabled": bool(admins)},
        "required_linear_history": {"enabled": bool(put.get("required_linear_history"))},
        "allow_force_pushes": {"enabled": bool(put.get("allow_force_pushes"))},
        "allow_deletions": {"enabled": bool(put.get("allow_deletions"))},
        "block_creations": {"enabled": bool(put.get("block_creations"))},
        "required_conversation_resolution": {"enabled": bool(put.get("required_conversation_resolution"))},
        "lock_branch": {"enabled": bool(put.get("lock_branch"))},
        "allow_fork_syncing": {"enabled": bool(put.get("allow_fork_syncing"))},
    }
    # a control that was null (off) is ABSENT from GitHub's answer
    for key in ("required_status_checks", "required_pull_request_reviews", "restrictions"):
        if put.get(key) is not None:
            doc[key] = put[key]
    return doc


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):  # replaced by the one-line log in handle_any
        pass

    def reply(self, status, obj=None):
        data = b"" if obj is None else json.dumps(obj).encode()
        self.send_response(status)
        if obj is not None:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def handle_any(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else b""
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            # a chunked request has no Content-Length: read it, so "a body was present" stays truthful
            chunks = []
            while True:
                size = int(self.rfile.readline().strip() or b"0", 16)
                if size == 0:
                    self.rfile.readline()
                    break
                chunks.append(self.rfile.read(size))
                self.rfile.readline()
            body = b"".join(chunks)
        path = self.path.split("?", 1)[0]
        method = self.command
        if method == "GET" and path == "/__requests":
            with LOCK:
                self.reply(200, RECORD)
            return
        status, obj = 404, {"message": "Not Found"}
        m = PROTECTION.match(path)
        if m:
            key = m.groups()
            with LOCK:
                if method == "GET":
                    if key in PROTECTED:
                        status, obj = 200, document(*key, PROTECTED[key])
                    else:
                        status, obj = 404, {"message": "Branch not protected"}
                elif method == "PUT":
                    problem = None
                    try:
                        parsed = json.loads(body) if body else None
                    except ValueError:
                        parsed = None
                    if not body:
                        problem = "no request body"
                    elif not isinstance(parsed, dict):
                        problem = "request body is not a JSON object"
                    else:
                        missing = [k for k in REQUIRED if k not in parsed]
                        if missing:
                            problem = "Invalid request. missing: " + ",".join(missing)
                    if problem:
                        status, obj = 422, {"message": "Invalid request: " + problem}
                    else:
                        PROTECTED[key] = parsed
                        status, obj = 200, document(*key, parsed)
                elif method == "DELETE":
                    if PROTECTED.pop(key, None) is None:
                        status, obj = 404, {"message": "Branch not protected"}
                    else:
                        status, obj = 204, None
        entry = {"method": method, "path": path, "body_present": bool(body),
                 "body": body.decode("utf-8", "replace"), "status": status}
        with LOCK:
            RECORD.append(entry)
        print("REQ %s %s body_present=%s body=%s -> %d" % (method, path, entry["body_present"],
              entry["body"] or "-", status), flush=True)
        self.reply(status, obj)

    do_GET = do_PUT = do_POST = do_PATCH = do_DELETE = handle_any


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()

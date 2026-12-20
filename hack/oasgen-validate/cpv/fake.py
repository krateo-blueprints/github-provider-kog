#!/usr/bin/env python3
"""Fake GitHub for repository custom property values (stdlib only, no real GitHub).

Log: one JSON object per line on stdout, {"t": epoch seconds, "m": method, "p": path, "s": status, "body": request body
(parsed JSON, or the raw string), "resp": response body (parsed)}. Test-only admin calls (/_marker, /_state, /_oob) carry
"admin": true and are never under /repos, so a count of PATCH requests on the properties path is the controller's alone.
The Authorization header is never logged. Port from env PORT (default 8080).

The organization defines exactly three properties (anything else is unknown to the fake):
  service-tier  string
  tags          multi_select
  other-prop    string
Owner probe-owner, any repo name; every repo exists, with no property set until a PATCH.

Routes:
  GET   /repos/probe-owner/<repo>/properties/values   200, a JSON array of {property_name, value} for the properties that are SET,
                                                      unset ones omitted, unpaged, no Link header. `value` is a string, or a SORTED
                                                      array of strings for multi_select. The array is ordered by property name.
  PATCH /repos/probe-owner/<repo>/properties/values   body {"properties": [{property_name, value}, ...]}. MERGES: properties not
                                                      listed are untouched. value null unsets. 204 with no body. property_name is
                                                      case-insensitive on write; the fake stores the schema spelling. A name that is
                                                      not defined is 422 {"message": "Unexpected property '<name>'"} and nothing at
                                                      all is applied (the request is validated whole). A list sent to a single-valued
                                                      property is 422 "Property '<name>' values must be strings"; a string sent to a
                                                      multi_select is 422 "Property '<name>' value must be a list of strings".
  Test-only control (GETs, not GitHub routes):
    /_marker/<name>                       logged only; the run slices the log between two markers
    /_state/<repo>                        {"properties": {<name>: <value>}} as stored, multi_select sorted
    /_oob/set/<repo>/<property>/<value>   sets a single-valued property out of band (a change made on GitHub, not by the controller)
    /_oob/unset/<repo>/<property>         unsets a property out of band
Anything else: 404 with UNHANDLED.

MEASURED AGAINST GITHUB (a throwaway repository, 2026-12-08, docs/usage.md "RepoCustomPropertyValue"): the listing omits unset
properties, is one unpaged array and returns multi_select values sorted; PATCH merges and null unsets; the name is case-insensitive
on write and the listing returns the schema's spelling; an undefined name is 422 "Unexpected property".
"""
import json, os, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, unquote

LOCK = threading.RLock()
SCHEMA = {"service-tier": "string", "tags": "multi_select", "other-prop": "string"}
CANON = {k.lower(): k for k in SCHEMA}
STORE = {}  # repo -> {schema name: str | sorted list of str}


def listing(repo):
    st = STORE.get(repo, {})
    return [{"property_name": k, "value": st[k]} for k in sorted(st)]


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, code, obj, body, admin=False):
        raw = b"" if code == 204 else json.dumps(obj).encode()
        self.send_response(code)
        if raw:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)
        entry = {"t": round(time.time(), 3), "m": self.command, "p": self.path, "s": code, "body": body, "resp": None if code == 204 else obj}
        if admin:
            entry["admin"] = True
        with LOCK:
            print(json.dumps(entry), flush=True)

    def patch_props(self, repo, body):
        props = body.get("properties") if isinstance(body, dict) else None
        if not isinstance(props, list) or not props:
            return 422, {"message": "Invalid request.\n\nFor 'properties/properties', nil is not an array."}
        todo = []
        for it in props:
            name = it.get("property_name") if isinstance(it, dict) else None
            if not isinstance(name, str) or name.lower() not in CANON:
                return 422, {"message": "Unexpected property '%s'" % name}
            canon = CANON[name.lower()]
            val = it.get("value")
            if val is not None:
                if SCHEMA[canon] == "multi_select":
                    if not isinstance(val, list) or not all(isinstance(x, str) for x in val):
                        return 422, {"message": "Property '%s' value must be a list of strings" % canon}
                    if len(set(val)) != len(val):
                        return 422, {"message": "Property '%s' values must be distinct" % canon}
                elif not isinstance(val, str):
                    return 422, {"message": "Property '%s' values must be strings" % canon}
            todo.append((canon, val))
        st = STORE.setdefault(repo, {})
        for canon, val in todo:
            if val is None:
                st.pop(canon, None)
            else:
                st[canon] = sorted(val) if isinstance(val, list) else val
        return 204, None

    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n).decode() if n else ""
        try:
            body = json.loads(raw) if raw else None
        except Exception:
            body = raw
        seg = [unquote(s) for s in urlsplit(self.path).path.strip("/").split("/")]
        m = self.command
        with LOCK:
            if m == "GET" and seg[0] == "_marker":
                return self.send(200, {}, body, True)
            if m == "GET" and seg[0] == "_state" and len(seg) == 2:
                return self.send(200, {"properties": dict(STORE.get(seg[1], {}))}, body, True)
            if m == "GET" and seg[:2] == ["_oob", "set"] and len(seg) == 5:
                STORE.setdefault(seg[2], {})[CANON[seg[3].lower()]] = seg[4]
                return self.send(200, {"properties": dict(STORE[seg[2]])}, body, True)
            if m == "GET" and seg[:2] == ["_oob", "unset"] and len(seg) == 4:
                STORE.setdefault(seg[2], {}).pop(CANON[seg[3].lower()], None)
                return self.send(200, {"properties": dict(STORE[seg[2]])}, body, True)
            if len(seg) == 5 and seg[:2] == ["repos", "probe-owner"] and seg[3:] == ["properties", "values"]:
                repo = seg[2]
                if m == "GET":
                    return self.send(200, listing(repo), body)
                if m == "PATCH":
                    code, obj = self.patch_props(repo, body)
                    return self.send(code, obj, body)
            return self.send(404, {"message": "Not Found", "UNHANDLED": True}, body)

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any


ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()

#!/usr/bin/env python3
"""Fake GitHub for organization custom properties and their per-repository values (stdlib only, no real GitHub).

This is the fake of the `cpv` layer of oasgen-validate. It models BOTH custom-property kinds of this chart, CustomProperty (the
organization's definition) and RepoCustomPropertyValue (one value on one repository), and can be reused by other end-to-end tests.

RUN IT STANDALONE
    PORT=8080 python3 fake.py          # PORT defaults to 8080; listens on 0.0.0.0; no state is persisted
then point the chart at it (githubBaseUrl=http://<host>:8080) or call it with any HTTP client. Any Authorization header is accepted.

LOG FORMAT: one JSON object per line on stdout:
    {"t": <epoch seconds>, "m": <method>, "p": <path>, "s": <status>, "body": <request body, parsed JSON or raw string or null>,
     "resp": <response body, parsed; null for 204>}
Test-only calls (/_marker, /_admin, /_state, /_defs, /_oob) additionally carry "admin": true. None of them is under /repos or /orgs, so
a count of PATCH/PUT/DELETE/GET on the GitHub paths is the controller's alone. The Authorization header is never logged.

ONE ORGANIZATION AND OWNER: `probe-owner` is both the organization (schema routes) and the repository owner. Any other org or owner is 404.

GITHUB ROUTES
  PUT    /orgs/probe-owner/properties/schema/<name>   upsert of the definition; the body REPLACES the stored definition. `value_type`
                                                      (string | single_select | multi_select | true_false | url) is required (else 422
                                                      Validation Failed). Stores required, default_value, description, allowed_values,
                                                      values_editable_by, require_explicit_values, regex. 200 with the stored definition,
                                                      plus property_name, source_type "organization" and url; unset fields are null,
                                                      required/require_explicit_values default false, values_editable_by "org_actors".
  GET    /orgs/probe-owner/properties/schema/<name>   200 with the definition, or 404 {"message": "Not Found"} when undefined.
  DELETE /orgs/probe-owner/properties/schema/<name>   204, and the property's value is dropped from EVERY repository the fake holds
                                                      (GitHub does this, docs/usage.md "RepoCustomPropertyValue"). Undefined: 404.
  GET    /repos/probe-owner/<repo>/properties/values  200, a JSON array of {property_name, value} for the properties that are SET,
                                                      unset ones omitted, unpaged, no Link header, ordered by name. `value` is a string,
                                                      or a SORTED array of strings for multi_select.
  PATCH  /repos/probe-owner/<repo>/properties/values  body {"properties": [{property_name, value}, ...]}. MERGES: properties not listed
                                                      are untouched; value null unsets. 204 with no body. property_name is case-insensitive
                                                      on write; the fake stores the schema spelling. The request is validated whole and
                                                      nothing is applied when one item is refused. 422 {"message": ...} with GitHub's texts:
                                                        Unexpected property '<name>'                         (property not defined)
                                                        Value '<value>' is not allowed for property '<name>' (single_select, true_false;
                                                                                                             multi_select checks each item)
                                                        Property '<name>' must match regular expression <regex>   (string, regex set)
                                                        Property '<name>' values must be distinct            (duplicate in a multi_select list)
                                                        Property '<name>' values must be strings             (a list sent to a single-valued property)
                                                        Property '<name>' value must be a list of strings    (a string sent to a multi_select)
  A repository exists only when seeded (admin route below). Any /repos/probe-owner/<repo>/... of an unseeded repository is
  404 {"message": "Not Found"}.

TEST-ONLY ADMIN ROUTES (all GET, all logged with "admin": true)
  /_marker/<name>                       logged only; a run slices the log between two markers
  /_admin/repo/<repo>                   seeds a repository (it exists from now on, with no value set)
  /_state/<repo>                        {"properties": {<name>: <value>}} as stored; admin 404 for an unseeded repository
  /_defs                                {"definitions": {<name>: <definition as GET returns it>}}
  /_oob/set/<repo>/<property>/<value>   sets a single-valued property on a seeded repository, as if changed on GitHub; bypasses the
                                        value validation, but the property must be defined (else admin 404)
  /_oob/unset/<repo>/<property>         unsets a property out of band
Anything else: 404 {"message": "Not Found", "UNHANDLED": true}.

MEASURED GITHUB BEHAVIOUR (a throwaway repository in a test organization, 2026-12-08; docs/usage.md "RepoCustomPropertyValue"):
the values listing omits unset properties, is one unpaged array with no Link header and returns multi_select values sorted; PATCH merges
and null unsets; the property name is case-insensitive on write and the listing returns the schema's spelling; the six 422 texts above;
deleting a property definition drops its value from every repository, after which a PATCH for it is 422 Unexpected property.

APPROXIMATIONS (not measured against GitHub for these endpoints):
  - 404 {"message": "Not Found"} for an unknown repository, an unknown org, and DELETE of an undefined property is standard GitHub
    behaviour, but was not measured for these endpoints.
  - The shape of the schema echo (null for unset fields, the defaults for required, values_editable_by, require_explicit_values) follows
    GitHub's documented response, not a recorded one. PUT is 200 for create and update alike.
  - The fake does not check that a single_select has allowed_values, that default_value is allowed, or that `regex` is valid RE2 (it uses
    Python re.search), and it does not enforce `required`, `values_editable_by` or `require_explicit_values`.
  - The 422 body is {"message": ...} plus a documentation_url, without GitHub's `status` or `errors` fields.
"""
import json, os, re, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, unquote

LOCK = threading.RLock()
ORG = "probe-owner"
TYPES = ("string", "single_select", "multi_select", "true_false", "url")
DEFS = {}    # property name (schema spelling) -> definition as GET returns it
REPOS = {}   # seeded repo -> {property name: str | sorted list of str}
DOC = "https://docs.github.com/rest/orgs/custom-properties-for-repos"


def canon(name):
    if isinstance(name, str):
        for k in DEFS:
            if k.lower() == name.lower():
                return k
    return None


def listing(repo):
    st = REPOS[repo]
    return [{"property_name": k, "value": st[k]} for k in sorted(st)]


def definition(name, body):
    return {
        "property_name": name,
        "url": "https://api.github.com/orgs/%s/properties/schema/%s" % (ORG, name),
        "source_type": "organization",
        "value_type": body["value_type"],
        "required": bool(body.get("required", False)),
        "default_value": body.get("default_value"),
        "description": body.get("description"),
        "allowed_values": body.get("allowed_values"),
        "values_editable_by": body.get("values_editable_by") or "org_actors",
        "require_explicit_values": bool(body.get("require_explicit_values", False)),
        "regex": body.get("regex"),
    }


def refuse(msg):
    return 422, {"message": msg, "documentation_url": DOC}


def check_value(name, d, val):
    """None when the value is acceptable, else a 422 message."""
    vt = d["value_type"]
    allowed = d.get("allowed_values")
    if vt == "true_false":
        allowed = ["true", "false"]
    if vt == "multi_select":
        if not isinstance(val, list) or not all(isinstance(x, str) for x in val):
            return "Property '%s' value must be a list of strings" % name
        if len(set(val)) != len(val):
            return "Property '%s' values must be distinct" % name
        for x in val:
            if allowed is not None and x not in allowed:
                return "Value '%s' is not allowed for property '%s'" % (x, name)
        return None
    if not isinstance(val, str):
        return "Property '%s' values must be strings" % name
    if vt in ("single_select", "true_false") and allowed is not None and val not in allowed:
        return "Value '%s' is not allowed for property '%s'" % (val, name)
    if vt == "string" and d.get("regex") and not re.search(d["regex"], val):
        return "Property '%s' must match regular expression %s" % (name, d["regex"])
    return None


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

    def notfound(self, body, admin=False):
        return self.send(404, {"message": "Not Found", "documentation_url": DOC}, body, admin)

    def patch_props(self, repo, body):
        props = body.get("properties") if isinstance(body, dict) else None
        if not isinstance(props, list) or not props:
            return refuse("Invalid request.\n\nFor 'properties/properties', nil is not an array.")
        todo = []
        for it in props:
            name = it.get("property_name") if isinstance(it, dict) else None
            c = canon(name)
            if c is None:
                return refuse("Unexpected property '%s'" % name)
            val = it.get("value")
            if val is not None:
                msg = check_value(c, DEFS[c], val)
                if msg:
                    return refuse(msg)
            todo.append((c, val))
        st = REPOS[repo]
        for c, val in todo:
            if val is None:
                st.pop(c, None)
            else:
                st[c] = sorted(val) if isinstance(val, list) else val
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
            # ---- test-only admin routes
            if m == "GET" and seg[0] == "_marker":
                return self.send(200, {}, body, True)
            if m == "GET" and seg[:2] == ["_admin", "repo"] and len(seg) == 3:
                REPOS.setdefault(seg[2], {})
                return self.send(200, {"repo": seg[2]}, body, True)
            if m == "GET" and seg == ["_defs"]:
                return self.send(200, {"definitions": DEFS}, body, True)
            if m == "GET" and seg[0] == "_state" and len(seg) == 2:
                if seg[1] not in REPOS:
                    return self.notfound(body, True)
                return self.send(200, {"properties": dict(REPOS[seg[1]])}, body, True)
            if m == "GET" and seg[0] == "_oob" and len(seg) >= 4 and seg[1] in ("set", "unset"):
                repo, c = seg[2], canon(seg[3])
                if repo not in REPOS or c is None:
                    return self.notfound(body, True)
                if seg[1] == "set" and len(seg) == 5:
                    REPOS[repo][c] = seg[4]
                elif seg[1] == "unset" and len(seg) == 4:
                    REPOS[repo].pop(c, None)
                else:
                    return self.notfound(body, True)
                return self.send(200, {"properties": dict(REPOS[repo])}, body, True)
            # ---- GitHub routes
            if len(seg) == 5 and seg[:3] == ["orgs", ORG, "properties"] and seg[3] == "schema":
                name = seg[4]
                if m == "PUT":
                    vt = body.get("value_type") if isinstance(body, dict) else None
                    if vt not in TYPES:
                        return self.send(422, {"message": "Validation Failed", "errors": [{"resource": "CustomProperty", "field": "value_type", "code": "invalid"}], "documentation_url": DOC}, body)
                    DEFS[name] = definition(name, body)
                    return self.send(200, DEFS[name], body)
                if m == "GET":
                    return self.send(200, DEFS[name], body) if name in DEFS else self.notfound(body)
                if m == "DELETE":
                    if name not in DEFS:
                        return self.notfound(body)
                    del DEFS[name]
                    for st in REPOS.values():
                        st.pop(name, None)
                    return self.send(204, None, body)
            if len(seg) == 5 and seg[:2] == ["repos", ORG] and seg[3:] == ["properties", "values"]:
                repo = seg[2]
                if repo not in REPOS:
                    return self.notfound(body)
                if m == "GET":
                    return self.send(200, listing(repo), body)
                if m == "PATCH":
                    code, obj = self.patch_props(repo, body)
                    return self.send(code, obj, body)
            return self.send(404, {"message": "Not Found", "UNHANDLED": True}, body)

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()

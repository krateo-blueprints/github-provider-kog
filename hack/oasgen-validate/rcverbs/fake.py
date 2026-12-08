#!/usr/bin/env python3
"""Fake GitHub for the rcverbs harness (VerbDeclarer, oasgen 1.7.0 / 1.8.0-rc.N / 1.8.0 / >= 1.8.1; arm 6 DeployKey, arm 7 RepoContent + Workflow). stdlib only, no real GitHub.
Log, one line on stdout, flushed: <ISO-UTC-ms>Z <METHOD> <path?query> <status> body=<json or ->   (Authorization never logged)
GET /_marker/<name> logs a marker line; GET /_reset clears all state. Owner/repo are whatever the CR says (not checked).
 Autolink (the kind has NO update verb):
  POST /repos/o/r/autolinks        -> 201 {id:101, key_prefix, url_template, is_alphanumeric} (echo of the create body)
  GET  /repos/o/r/autolinks/101    -> 200, key_prefix and is_alphanumeric echo the create body, url_template is ALWAYS
                                      "https://drift.example/browse/<num>" (differs from every CR we apply, before and
                                      after the spec edit), so compareScope fullSpec reports drift on every pass
  PUT/PATCH/DELETE on autolinks    -> 405 (logged; none expected)
 Issue (the kind has NO delete verb):
  POST /repos/o/r/issues           -> 201 {number:7, id, node_id, html_url, state:open, comments:0, title}
  GET  /repos/o/r/issues/7         -> 200 same body, title = the created title (matches the spec, so Ready)
  PATCH /repos/o/r/issues/7        -> 200 (stores title)
  DELETE anything                  -> 405 (logged; the harness counts these, expected 0)
 Label (declares update; state kept per label name, one dict each):
  POST /repos/o/r/labels           -> 201 label
  GET  /repos/o/r/labels/<name>    -> 200, color is "ffffff" (DRIFT vs the CR) until the first PATCH, then the patched value
  PATCH /repos/o/r/labels/<name>   -> 200, stores color/description/name from the body
  DELETE                           -> 204
  lb-3 = "kog-label-3" (SETTLES ON ITS OWN): GET color "ffffff" until T3 (480 s, env T3_S) after its POST, then the CR color;
         PATCH -> 200, changes nothing. lb-4 = "kog-label-4" (IGNORES WRITES WHILE SETTLING): stored color "ffffff" after the POST;
         a PATCH earlier than T4 (330 s, env T4_S) after the POST is answered 200 and DISCARDED; at or after T4 it sets the stored
         color from its body; GET returns the stored color. Every lb-3/lb-4 PATCH log line ends with " ##meta applied=<0|1> age=<s>".
  lb-1 = name "kog-label" (control: its PATCH fixes the drift). lb-2 = name "kog-label-2" (UNFIXABLE: every PATCH is accepted
  with 200 and stored, but GET always returns color "ffffff", so drift never resolves and the controller latches).
 DeployKey (arm 6, added 2026-12-01; the kind has NO update verb, compareScope identifiersAndStatus):
  POST /repos/o/r/keys             -> 201 {id:7001, key, title, read_only (echo of the body), url, verified:true, created_at}
  GET  /repos/o/r/keys/7001        -> 200 the stored object (404 before the POST or for another id)
  DELETE /repos/o/r/keys/7001      -> 204
  PUT/PATCH on keys/<id>           -> 405 (logged; none expected: the kind declares no update)
 RepoContent (arm 7, added 2026-12-02; state per path, the kind declares create/update = PUT, get, delete):
  PUT /repos/o/r/contents/<path>   -> 201 if <path> unknown (stored) else 200 (stored content replaced); body {message, content, sha?, branch?,
                                      committer?, author?}; the sha in the body is NOT validated. Response {"content": {name, path, sha (NEW 40-hex on
                                      every PUT), html_url, type:"file"}, "commit": {sha, message}}. Every contents PUT logs
                                      " ##meta message=<JSON string, spaces written as \\u0020 so it is one token> content=<body content>"
  GET /repos/o/r/contents/<path>[?ref=] -> 200 {name, path, sha (current), type:"file", encoding:"base64", content (stored base64 with "\\n" every 60
                                      chars and at the end, as GitHub does), html_url, ...} or 404 if unknown. NEVER message/committer/author/branch.
 Workflow (arm 7; ids 1001 and 1002 only, state per id, default "active"):
  GET /repos/o/r/actions/workflows/<id>          -> 200 {id (int), node_id "W_<id>", name "wf-<id>", path ".github/workflows/wf-<id>.yml", state, html_url, badge_url}
  PUT /repos/o/r/actions/workflows/<id>/enable   -> 204 (state active); .../disable -> 204 (state disabled_manually); other ids -> 404
Anything else -> 404 and logged with UNHANDLED in the response (the harness greps for it).
"""
import json, os, threading, datetime, time, base64, hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, unquote
LOCK = threading.RLock()
T3 = float(os.environ.get("T3_S", "480")); T4 = float(os.environ.get("T4_S", "330"))  # arm 5 timings, seconds after the label POST
UNFIXABLE = {"kog-label-2"}  # lb-2: PATCH answers 200 but GET color stays "ffffff" forever (drift a PATCH cannot fix)
ST = {}
def reset():
    ST.clear(); ST.update(autolink=None, issue=None, labels={}, key=None, rc={}, rcn=0, wf={"1001": "active", "1002": "active"})
reset()
def now(): return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def send(self, code, obj=None, body="-", extra=""):
        raw = b"" if obj is None else json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(raw))); self.end_headers()
        self.wfile.write(raw)
        with LOCK: print("%s %s %s %s body=%s%s" % (now(), self.command, self.path, code, body, (" ##meta " + extra) if extra else ""), flush=True)
    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0); b = self.rfile.read(n).decode() if n else ""
        body = b.replace("\n", " ") if b else "-"
        try: j = json.loads(b) if b else {}
        except Exception: j = {}
        if not isinstance(j, dict): j = {}
        p = urlsplit(self.path).path; m = self.command; seg = p.strip("/").split("/")
        with LOCK:
            if p == "/_reset": reset(); return self.send(200, {}, body)
            if p.startswith("/_marker/"): return self.send(200, {}, body)
            if len(seg) >= 4 and seg[0] == "repos" and seg[3] == "autolinks":
                if len(seg) == 4 and m == "POST":
                    ST["autolink"] = {"id": 101, "key_prefix": j.get("key_prefix"), "url_template": j.get("url_template"),
                                      "is_alphanumeric": j.get("is_alphanumeric", True)}
                    return self.send(201, ST["autolink"], body)
                if len(seg) == 5 and m == "GET":
                    a = ST["autolink"]
                    if not a or seg[4] != "101": return self.send(404, {"message": "Not Found"}, body)
                    return self.send(200, dict(a, url_template="https://drift.example/browse/<num>"), body)
                if len(seg) == 5 and m in ("PUT", "PATCH", "DELETE"): return self.send(405, {"message": "Method Not Allowed"}, body)
            if len(seg) >= 4 and seg[0] == "repos" and seg[3] == "keys":
                if len(seg) == 4 and m == "POST":
                    ST["key"] = {"id": 7001, "key": j.get("key"), "title": j.get("title"), "read_only": j.get("read_only"),
                                 "url": "https://api.github.com/repos/%s/%s/keys/7001" % (seg[1], seg[2]), "verified": True,
                                 "created_at": "2026-12-01T00:00:00Z"}
                    return self.send(201, ST["key"], body)
                if len(seg) == 5 and m in ("GET", "DELETE"):
                    if not ST["key"] or seg[4] != "7001": return self.send(404, {"message": "Not Found"}, body)
                    if m == "DELETE": ST["key"] = None; return self.send(204, None, body)
                    return self.send(200, ST["key"], body)
                if len(seg) == 5 and m in ("PUT", "PATCH"): return self.send(405, {"message": "Method Not Allowed"}, body)
            if len(seg) >= 4 and seg[0] == "repos" and seg[3] == "issues":
                def issue():
                    i = ST["issue"]
                    return {"number": 7, "id": 9007, "node_id": "I_kgDOprobe", "html_url": "https://github.example/%s/%s/issues/7" % (seg[1], seg[2]),
                            "state": "open", "comments": 0, "title": i["title"]}
                if len(seg) == 4 and m == "POST":
                    ST["issue"] = {"title": j.get("title")}; return self.send(201, issue(), body)
                if len(seg) == 5 and m in ("GET", "PATCH"):
                    if not ST["issue"] or seg[4] != "7": return self.send(404, {"message": "Not Found"}, body)
                    if m == "PATCH" and "title" in j: ST["issue"]["title"] = j["title"]
                    return self.send(200, issue(), body)
                if len(seg) == 5 and m == "DELETE": return self.send(405, {"message": "Method Not Allowed"}, body)
            if len(seg) >= 4 and seg[0] == "repos" and seg[3] == "labels":
                # per-object state keyed by label name (lb-1 = "kog-label", lb-2 = "kog-label-2"), separate dicts
                def label(l):
                    age = time.time() - l["t0"]
                    if l["name"] == "kog-label-3": shown = l["color"] if age >= T3 else "ffffff"   # settles on its own at T3
                    elif l["name"] == "kog-label-4": shown = l["stored"]                            # ignores writes until T4
                    else: shown = l["color"] if (l["patched"] and l["name"] not in UNFIXABLE) else "ffffff"
                    return {"id": 5005, "node_id": "LA_kgDOprobe", "url": "https://api.github.example/repos/%s/%s/labels/%s" % (seg[1], seg[2], l["name"]),
                            "name": l["name"], "color": shown, "description": l.get("description"), "default": False}
                if len(seg) == 4 and m == "POST":
                    l = ST["labels"][j.get("name")] = {"name": j.get("name"), "color": j.get("color"), "description": j.get("description"), "patched": False,
                                                            "t0": time.time(), "stored": "ffffff"}
                    return self.send(201, label(l), body)
                if len(seg) == 5 and m in ("GET", "PATCH", "DELETE"):
                    l = ST["labels"].get(seg[4])
                    if not l: return self.send(404, {"message": "Not Found"}, body)
                    if m == "DELETE": del ST["labels"][seg[4]]; return self.send(204, None, body)
                    if m == "PATCH" and l["name"] in ("kog-label-3", "kog-label-4"):
                        age = time.time() - l["t0"]
                        if l["name"] == "kog-label-3": applied = 0                       # lb-3: PATCH answers 200 and changes nothing
                        elif age >= T4:
                            applied = 1
                            if "color" in j: l["stored"] = j["color"]
                        else: applied = 0                                                 # lb-4: discarded while settling
                        return self.send(200, label(l), body, "applied=%d age=%.1f" % (applied, age))
                    if m == "PATCH":
                        for k in ("color", "description"):
                            if k in j: l[k] = j[k]
                        if "new_name" in j:
                            del ST["labels"][seg[4]]; l["name"] = j["new_name"]; ST["labels"][l["name"]] = l
                        l["patched"] = True
                    return self.send(200, label(l), body)
            if len(seg) >= 5 and seg[0] == "repos" and seg[3] == "contents":
                cp = unquote("/".join(seg[4:])); base = "https://github.com/%s/%s/blob/main/%s" % (seg[1], seg[2], cp)
                if m == "PUT":
                    new = cp not in ST["rc"]; ST["rcn"] += 1
                    sha = hashlib.sha1(("%s#%d" % (cp, ST["rcn"])).encode()).hexdigest()
                    ST["rc"][cp] = {"content": j.get("content") or "", "sha": sha}
                    meta = "message=%s content=%s" % (json.dumps(j.get("message")).replace(" ", "\\u0020"), j.get("content"))
                    return self.send(201 if new else 200, {"content": {"name": cp.split("/")[-1], "path": cp, "sha": sha, "html_url": base, "type": "file"},
                                                           "commit": {"sha": hashlib.sha1(("c" + sha).encode()).hexdigest(), "message": j.get("message")}}, body, meta)
                if m == "GET":
                    f = ST["rc"].get(cp)
                    if not f: return self.send(404, {"message": "Not Found"}, body)
                    c = f["content"]; wrapped = "".join(c[i:i + 60] + "\n" for i in range(0, len(c), 60))
                    return self.send(200, {"name": cp.split("/")[-1], "path": cp, "sha": f["sha"], "size": len(c), "type": "file", "encoding": "base64",
                                           "content": wrapped, "html_url": base}, body)
            if len(seg) >= 6 and seg[0] == "repos" and seg[3] == "actions" and seg[4] == "workflows":
                wid = seg[5]
                if wid not in ST["wf"]: return self.send(404, {"message": "Not Found"}, body)
                if len(seg) == 6 and m == "GET":
                    return self.send(200, {"id": int(wid), "node_id": "W_" + wid, "name": "wf-" + wid, "path": ".github/workflows/wf-%s.yml" % wid, "state": ST["wf"][wid],
                                           "html_url": "https://github.com/%s/%s/blob/main/.github/workflows/wf-%s.yml" % (seg[1], seg[2], wid),
                                           "badge_url": "https://github.com/%s/%s/workflows/wf-%s/badge.svg" % (seg[1], seg[2], wid)}, body)
                if len(seg) == 7 and m == "PUT" and seg[6] in ("enable", "disable"):
                    ST["wf"][wid] = "active" if seg[6] == "enable" else "disabled_manually"; return self.send(204, None, body)
            return self.send(404, {"message": "Not Found", "UNHANDLED": True}, body)
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any
ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), H).serve_forever()

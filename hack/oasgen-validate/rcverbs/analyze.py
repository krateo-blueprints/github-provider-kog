#!/usr/bin/env python3
"""analyze.py for rcverbs. Subcommands:
  rec PHASE T NAME KIND MODE   (MODE obj|gone|err; obj/err read stdin = kubectl get -o json) -> one JSON line on stdout
  report OUTDIR VERSION        -> tables plus EXPECT lines (VERSION 1.7.0 | 1.8.0-rc.N N>=1 | 1.8.0 | X.Y.Z >= 1.8.1 | 1.8.2-rc.N)
Run with python3 -I."""
import json, os, sys, re
from urllib.parse import unquote
from collections import Counter, OrderedDict

NS = "krateo-system"
AL, IS, LB, LB2, LB3, LB4 = "al-1", "is-1", "lb-1", "lb-2", "lb-3", "lb-4"
RC1, RC2, WF = "rc-content", "rc-msg", "wf-1"  # arm 7 (RepoContent x2, Workflow), also kept OUT of KINDS (old runs have no data)
DK = "dk-1"  # arm 6 (DeployKey), kept OUT of KINDS: runs from before arm 6 have no dk-1 data and must not fail the generic loops
KINDS = ((AL, "autolink"), (IS, "issue"), (LB, "label"), (LB2, "label"), (LB3, "label"), (LB4, "label"))  # lb-2 shares the Label controller (logs read once)
M_NOTUPD = "not updating"
def classify(ver):
    """before = 1.7.0; rc1 = 1.8.0-rc.1 (measured); fix = 1.8.0-rc.N N>=2 and 1.8.0 (expected to carry #1046's fix);
    fixed = plain X.Y.Z >= 1.8.1 (also #1052 and #1053 fixed); else None"""
    if ver == "1.7.0": return "before"
    if ver == "1.8.0-rc.1": return "rc1"
    if ver == "1.8.0" or re.fullmatch(r"1\.8\.0-rc\.[1-9][0-9]*", ver): return "fix"
    if re.fullmatch(r"1\.8\.2-rc\.[1-9][0-9]*", ver): return "fixed"   # arm 7 (2026-12-02): 1.8.2-rc.N inherits every "fixed" expectation; is182() adds the new ones
    m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", ver)
    if m and tuple(int(x) for x in m.groups()) >= (1, 8, 1): return "fixed"   # >= 1.8.1: #1052 + #1053 fixed (pre-registered 2026-12-01)
    return None
def is182(ver):
    """column 182 (arm 7): 1.8.2-rc.N (N>=1) and plain X.Y.Z >= 1.8.2; these are also classify() == "fixed" """
    if re.fullmatch(r"1\.8\.2-rc\.[1-9][0-9]*", ver): return True
    m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", ver)
    return bool(m and tuple(int(x) for x in m.groups()) >= (1, 8, 2))
def is182rc(ver):
    return bool(re.fullmatch(r"1\.8\.2-rc\.[1-9][0-9]*", ver))
def dig(s):
    """arm 8: first 12 hex of sha256(Go json.Marshal(string s)). Go escapes <, >, & and U+2028/2029 as \\uXXXX and emits other UTF-8 raw."""
    import hashlib
    j = json.dumps(s, ensure_ascii=False).replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026").replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")
    return hashlib.sha256(j.encode("utf-8")).hexdigest()[:12]
def parse_ts(z):
    import datetime
    return datetime.datetime.strptime(z, "%Y-%m-%dT%H:%M:%S.%fZ").replace(tzinfo=datetime.timezone.utc).timestamp()
def ev_msg(e): return e.get("message") or e.get("note") or ""
M_NODEL = "No delete verb is declared for this kind"
M_SYNCED = "Successfully requested update of external resource"

def cmd_rec(a):
    phase, t, name, kind, mode = a
    base = {"phase": phase, "t": float(t), "name": name, "kind": kind}
    raw = sys.stdin.read() if mode in ("obj", "err") else ""
    if mode == "gone":
        base["present"] = False
    elif mode == "err":
        base["error"] = raw.strip()[:300]
    else:
        o = json.loads(raw); m = o["metadata"]; st = o.get("status") or {}
        c = {x["type"]: x for x in st.get("conditions", [])}
        r, s = c.get("Ready", {}), c.get("Synced", {})
        base.update(present=True, ready=[r.get("status"), r.get("reason")], rmsg=(r.get("message") or "")[:160],
                    synced=[s.get("status"), s.get("reason")], smsg=(s.get("message") or "")[:160],
                    gen=m.get("generation"), number=st.get("number"), id=st.get("id"),
                    has_obsgen="observedGeneration" in st, obsgen=st.get("observedGeneration"), rogen=r.get("observedGeneration"),
                    ann_sig=(m.get("annotations") or {}).get("krateo.io/drift-signature") is not None,
                    ann_rep=(m.get("annotations") or {}).get("krateo.io/drift-repeats"),
                    deleting=bool(m.get("deletionTimestamp")), finalizers=m.get("finalizers") or [],
                    ann_asd=(m.get("annotations") or {}).get("krateo.io/applied-spec-digest"),   # arm 8 (2026-12-02): FULL annotation value
                    spec_msg=(o.get("spec") or {}).get("message"), spec_content=(o.get("spec") or {}).get("content"))
    print(json.dumps(base))

def load_jsonl(p):
    return [json.loads(l) for l in open(p) if l.strip()]

def parse_fake(p):
    reqs, markers = [], OrderedDict()
    for ln in open(p, errors="replace"):
        parts = ln.rstrip("\n").split(" ", 4)
        if len(parts) < 5: continue
        ts, meth, path, code, body = parts
        if path.startswith("/_marker/"):
            markers[path[len("/_marker/"):]] = ts; continue
        if path == "/_reset": continue
        body = body[5:] if body.startswith("body=") else body
        meta = {}
        if " ##meta " in body:
            body, _, mt = body.partition(" ##meta ")
            meta = dict(kv.split("=", 1) for kv in mt.split() if "=" in kv)
            if "message" in meta:   # arm 7: the fake writes the contents-PUT message as a one-token JSON string (spaces as \\u0020)
                try: meta["message"] = json.loads(meta["message"])
                except Exception: pass
        try:
            j = json.loads(body); keys = ",".join(sorted(j)) if isinstance(j, dict) else "-"
        except Exception:
            keys = "-"
        reqs.append({"ts": ts, "m": meth, "p": path.split("?")[0], "code": code, "keys": keys, "unh": "UNHANDLED" in ln, "meta": meta})
    return reqs, markers

def ev_name(e):
    o = e.get("involvedObject") or e.get("regarding") or {}
    return o.get("name")
def ev_count(e):
    return e.get("count") or (e.get("series") or {}).get("count") or 1
def ev_tab(items, name):
    c = Counter()
    for e in items:
        if ev_name(e) == name: c[(e.get("type"), e.get("reason"))] += ev_count(e)
    return c

def seq(recs):
    """compressed (ready, synced) sequence: list of (t, 'Ready=S/R Synced=S/R')"""
    out = []
    for r in recs:
        if not r.get("present") or "error" in r: continue
        k = "Ready=%s/%s Synced=%s/%s" % (r["ready"][0], r["ready"][1], r["synced"][0], r["synced"][1])
        if not out or out[-1][1] != k: out.append((r["t"], k))
    return out

def cmd_report(a):
    out, ver = a
    cls = classify(ver)
    if cls is None:
        print("REFUSE: version %s" % ver); return 2
    rc = cls != "before"
    res = []
    def expect(label, ok, got):
        print("EXPECT %s: %s (got %s)" % (label, "PASS" if ok else "FAIL", got)); res.append(ok)
    def failed(what):
        print("INSTRUMENT FAILED: %s" % what); res.append(False)
    meta = {}
    try:
        for ln in open(os.path.join(out, "meta.txt")):
            if "=" in ln:
                k, v = ln.strip().split("=", 1); meta[k] = v
    except Exception as e:
        failed("meta.txt unreadable: %s" % e); return 1
    ta = float(meta.get("apply_t", 0)); tp1 = float(meta.get("p1_end_t", 0)); te = float(meta.get("edit_t", 0)); td = float(meta.get("delete_t", 0))
    try: snaps = load_jsonl(os.path.join(out, "snaps.jsonl"))
    except Exception as e:
        failed("snaps.jsonl unreadable: %s" % e); return 1
    by = {n: [r for r in snaps if r["name"] == n] for n, _ in KINDS}
    for n, _ in KINDS:
        if not [r for r in by[n] if r.get("present")]: failed("no present snapshot of %s" % n)
    errs = [r for r in snaps if "error" in r]
    print("snapshots: %d total, %d get errors (not counted as gone)" % (len(snaps), len(errs)))
    try:
        reqs, markers = parse_fake(os.path.join(out, "fake-final.log"))
        if not reqs: failed("fake-final.log has no request lines")
    except Exception as e:
        failed("fake-final.log unreadable: %s" % e); reqs, markers = [], {}
    for mk in ("apply", "p1end", "p2"):
        if mk not in markers: failed("marker %s absent from the fake log" % mk)
    evs = {}
    for st in ("p1", "final"):
        try:
            evs[st] = json.load(open(os.path.join(out, "events-%s.json" % st)))["items"]
            if not isinstance(evs[st], list): raise ValueError("no items")
        except Exception as e:
            failed("events-%s.json unreadable: %s" % (st, e)); evs[st] = []
    logs = {}
    for st in ("p1", "final"):
        for n, low in KINDS:
            if (st, low) in logs: continue
            p = os.path.join(out, "rdc-%s-%s.log" % (st, low))
            try:
                txt = open(p, errors="replace").read()
                if len([l for l in txt.splitlines() if l.strip()]) < 3: failed("%s has fewer than 3 lines" % os.path.basename(p))
                logs[(st, low)] = txt
            except Exception as e:
                failed("%s unreadable: %s" % (p, e)); logs[(st, low)] = ""
    # images
    print("-- controller pod images (pods.json)")
    try:
        pods = json.load(open(os.path.join(out, "pods.json")))["items"]
        imgs = {k: [] for k in ("autolink", "issue", "label", "deploykey", "repocontent", "workflow")}   # controller -> [(pod, image)]
        for p in pods:
            nm = p["metadata"]["name"]
            if not nm.startswith(("github-provider-kog-", "oasgen-provider")): continue
            for c in (p.get("status") or {}).get("containerStatuses", []):
                print("  %s %s image=%s imageID=%s" % (nm, c["name"], c.get("image"), c.get("imageID")))
                for k in imgs:
                    if nm.startswith("github-provider-kog-%s-controller-" % k): imgs[k].append((nm, c.get("image") or ""))
        want_img = "rest-dynamic-controller:%s" % ver
        status = {k: ("MISSING" if not v else ("ok" if all(want_img in i for _, i in v) else "WRONG IMAGE")) for k, v in imgs.items()}
        expect("IMG all 6 controllers (autolink, issue, label, deploykey, repocontent, workflow) present and each image contains %s" % want_img, all(x == "ok" for x in status.values()), ", ".join("%s=%s" % kv for kv in status.items()))
    except Exception as e:
        failed("pods.json unreadable: %s" % e)
    # ---- condition sequences
    print("-- condition sequences (offset s from apply; one row per change)")
    for n, low in KINDS:
        print("  %s:" % n)
        for t, k in seq(by[n]): print("    +%5.0f  %s" % (t - ta, k))
        last = [r for r in by[n] if r.get("present") and "error" not in r][-1:]
        for r in last: print("    last smsg=%r rmsg=%r gen=%s number=%s id=%s" % (r["smsg"], r["rmsg"], r["gen"], r["number"], r["id"]))
    # ---- events
    print("-- events by (type, reason) at end of phase 1 / final")
    for n, _ in KINDS:
        for st in ("p1", "final"):
            print("  %s %-5s %s" % (n, st, dict(("%s/%s" % k, v) for k, v in sorted(ev_tab(evs[st], n).items(), key=lambda x: str(x))) or "-"))
    # ---- requests
    print("-- requests as sent (method path-prefix code bodykeys): count")
    def kind_of(p):
        p = unquote(p)
        if "/contents/kog/content.txt" in p: return RC1
        if "/contents/kog/msg.txt" in p: return RC2
        if "/contents/kog/down.txt" in p: return "rc-down"   # arm 8
        if "/actions/workflows/" in p: return WF
        # lb-2 is told apart by the label name in the path; the label POST (no name in the path) is counted under lb-1
        for key, n in (("/autolinks", AL), ("/issues", IS), ("/keys", DK), ("/labels/kog-label-2", LB2), ("/labels/kog-label-3", LB3), ("/labels/kog-label-4", LB4), ("/labels", LB)):
            if key in p: return n
        return None
    c = Counter((kind_of(r["p"]), r["m"], r["p"], r["code"], r["keys"]) for r in reqs)
    for k, v in sorted(c.items(), key=lambda x: str(x)): print("  %s %s %s %s [%s] x%d" % (k[0], k[1], k[2], k[3], k[4], v))
    unh = [r for r in reqs if r["unh"]]
    print("  UNHANDLED 404s: %d %s" % (len(unh), sorted({(r["m"], r["p"]) for r in unh})[:5]))
    def n_req(kn, meths):
        return sum(1 for r in reqs if kind_of(r["p"]) == kn and r["m"] in meths)
    # ---- Autolink
    A = by[AL]; Ap1 = [r for r in A if r.get("present") and r["t"] <= tp1]; Ap2 = [r for r in A if r.get("present") and r["t"] > te]
    def ever(rs, st, rea=None): return [r for r in rs if r.get("ready") and r["ready"][0] == st and (rea is None or r["ready"][1] == rea)]
    if not Ap1 or not Ap2: failed("Autolink lacks snapshots in phase 1 or 2")
    else:
        expect("AL1 POST /autolinks exactly 1 (the create)", n_req(AL, ("POST",)) == 1, n_req(AL, ("POST",)))
        expect("AL2 PUT/PATCH/DELETE on /autolinks == 0 (no vendor write beyond the create)", n_req(AL, ("PUT", "PATCH", "DELETE")) == 0, n_req(AL, ("PUT", "PATCH", "DELETE")))
        evtot = lambda st, reason, typ: sum(v for (t, r), v in ev_tab(evs[st], AL).items() if r == reason and (typ is None or t == typ))
        upd1, upd2 = evtot("p1", "UpdatedExternalResource", "Normal"), evtot("final", "UpdatedExternalResource", "Normal")
        smsg = sum(1 for r in Ap1 + Ap2 if M_SYNCED in r["smsg"])
        if not rc:
            nu = ever(Ap1, "False", "ResourceNotUpToDate")
            expect("AL3 Ready=False/ResourceNotUpToDate seen within 120 s of apply (spec ~+30 s)", bool(nu) and nu[0]["t"] - ta <= 120, ("+%.0f s" % (nu[0]["t"] - ta)) if nu else "never")
            dn = ever(Ap1, "False", "DriftNotConverging")
            expect("AL4 Ready=False/DriftNotConverging seen in phase 1 (spec ~+665 s; 5 checks at 180 s resync)", bool(dn), ("first +%.0f s" % (dn[0]["t"] - ta)) if dn else "never")
            expect("AL5 Ready=True never seen in phase 1 or 2", not ever(Ap1 + Ap2, "True"), len(ever(Ap1 + Ap2, "True")))
            expect("AL6 Synced=True with message %r seen, Synced=False never" % M_SYNCED, smsg >= 1 and not [r for r in Ap1 + Ap2 if r["synced"][0] == "False"], "msg snaps %d" % smsg)
            expect("AL7 Normal UpdatedExternalResource events >= 1 at end of phase 1", upd1 >= 1, upd1)
            expect("AL8 spec edit: UpdatedExternalResource count rises in phase 2", upd2 > upd1, "%d -> %d" % (upd1, upd2))
            expect("AL9 spec edit: Ready never True and 0 UpdateNotDeclared events", not ever(Ap2, "True") and evtot("final", "UpdateNotDeclared", None) == 0, "UpdateNotDeclared events %d" % evtot("final", "UpdateNotDeclared", None))
            expect("AL10 Ready=False/ResourceNotUpToDate or DriftNotConverging at the last snapshot", Ap2[-1]["ready"][0] == "False", Ap2[-1]["ready"])
        else:
            un = ever(Ap1, "True", "UpdateNotDeclared")
            expect("AL3 Ready=True/UpdateNotDeclared seen in phase 1", bool(un), ("first +%.0f s" % (un[0]["t"] - ta)) if un else "never")
            expect("AL4 Ready=False/DriftNotConverging never seen (whole run)", not ever(Ap1 + Ap2, "False", "DriftNotConverging"), len(ever(Ap1 + Ap2, "False", "DriftNotConverging")))
            expect("AL5 last snapshot of phase 1 is Ready=True/UpdateNotDeclared", Ap1[-1]["ready"] == ["True", "UpdateNotDeclared"], Ap1[-1]["ready"])
            expect("AL6 Normal UpdatedExternalResource events == 0 (whole run)", upd2 == 0, upd2)
            expect("AL7 message %r seen in 0 snapshots" % M_SYNCED, smsg == 0, smsg)
            expect("AL8 spec edit (gen rises): last snapshot Ready=True/UpdateNotDeclared", Ap2[-1]["ready"] == ["True", "UpdateNotDeclared"] and (Ap2[-1].get("gen") or 0) > (Ap1[-1].get("gen") or 0), "%s gen %s -> %s" % (Ap2[-1]["ready"], Ap1[-1].get("gen"), Ap2[-1].get("gen")))
            print("  info: UpdateNotDeclared events (any type) total %d" % evtot("final", "UpdateNotDeclared", None))
            if cls == "rc1": print("  note: on 1.8.0-rc.1 AL4 and AL5 failures are the MEASURED baseline (#1046); the expectations are the fix's")
        nu_al = sum(ev_count(e) for e in evs["final"] if ev_name(e) == AL and e.get("type") == "Warning" and e.get("reason") == "ResourceUpdated" and ev_msg(e).startswith(M_NOTUPD))
        want = 0 if cls in ("fix", "fixed") else 1
        expect("AL11 Warning/ResourceUpdated events on al-1 with message starting %r == %d (%s)" % (M_NOTUPD, want, "latch skipped, #1046 fix" if want == 0 else "latch fired, measured"), nu_al == want, nu_al)
        if cls == "fixed":
            nd_al = sum(ev_count(e) for e in evs["final"] if ev_name(e) == AL and e.get("type") == "Warning" and e.get("reason") == "DriftNotConverging" and ev_msg(e).startswith(M_NOTUPD))
            expect("AL11b (>= 1.8.1 only) Warning/DriftNotConverging events on al-1 with message starting %r == 0 (the renamed latch event must not appear either)" % M_NOTUPD, nd_al == 0, nd_al)
    # ---- Issue
    I = by[IS]; Ip1 = [r for r in I if r.get("present") and r["t"] <= tp1]; Ip2 = [r for r in I if r["phase"] == "p2"]
    if not Ip1: failed("no Issue phase 1 snapshots")
    else:
        rd = [r for r in Ip1 if r["ready"] == ["True", "Available"] or r["ready"][0] == "True"]
        expect("IS1 Ready=True with status.number == 7 before the delete", bool(rd) and Ip1[-1]["ready"][0] == "True" and Ip1[-1]["number"] in (7, "7"), "%s number=%s" % (Ip1[-1]["ready"], Ip1[-1]["number"]))
        gone = [r for r in Ip2 if r.get("present") is False]
        expect("IS2 CR gone (finalizer released) within 300 s of the delete", bool(gone), ("+%.0f s" % (gone[0]["t"] - td)) if gone else "never")
        expect("IS3 DELETE requests to the fake == 0", n_req(IS, ("DELETE",)) == 0, n_req(IS, ("DELETE",)))
        dnd = sum(v for (t, r), v in ev_tab(evs["final"], IS).items() if r == "DeleteNotDeclared")
        dnw = sum(v for (t, r), v in ev_tab(evs["final"], IS).items() if r == "DeleteNotDeclared" and t == "Warning")
        line = logs[("final", "issue")].count(M_NODEL)
        if not rc:
            expect("IS4 DeleteNotDeclared events == 0", dnd == 0, dnd)
            expect("IS5 RDC log line %r >= 1" % M_NODEL, line >= 1, line)
        else:
            expect("IS4 exactly 1 Warning event DeleteNotDeclared (and no other type)", dnw == 1 and dnd == 1, "warning %d any %d" % (dnw, dnd))
            expect("IS5 RDC log line %r absent (0)" % M_NODEL, line == 0, line)
    # ---- Label
    L = by[LB]; Lp = [r for r in L if r.get("present")]
    if Lp:
        expect("LB1 >= 1 PATCH on /labels (updates still flow)", n_req(LB, ("PATCH",)) >= 1, n_req(LB, ("PATCH",)))
        expect("LB2 Ready=True at the last snapshot before p2 and never UpdateNotDeclared", [r for r in Lp if r["t"] <= tp1][-1]["ready"][0] == "True" and not ever(Lp, "True", "UpdateNotDeclared"), [r for r in Lp if r["t"] <= tp1][-1]["ready"])
        expect("LB3 0 UpdateNotDeclared / DeleteNotDeclared events on the Label", sum(v for (t, r), v in ev_tab(evs["final"], LB).items() if r in ("UpdateNotDeclared", "DeleteNotDeclared")) == 0, "-")
    # ---- lb-2: update declared, drift a PATCH cannot fix -> the latch must work on EVERY version
    L2 = [r for r in by[LB2] if r.get("present") and "error" not in r]
    if L2 and "p1end" in markers:
        p1e = parse_ts(markers["p1end"])
        g1 = [r.get("gen") for r in L2 if r["t"] <= tp1]
        if not g1 or any(g is None for g in g1): failed("LC0 lb-2 metadata.generation unreadable in some phase-1 snapshot")
        else: expect("LC0 lb-2 generation constant (1) through phase 1 (a generation change resets the drift count)", set(g1) == {1}, sorted(set(g1)))
        patches = [parse_ts(r["ts"]) for r in reqs if kind_of(r["p"]) == LB2 and r["m"] == "PATCH"]
        n1 = sum(1 for t in patches if t <= p1e)
        # LC1 and LC3 DELIBERATELY encode the pre-v1.41.0 contract (4 PATCH, 1 latch event); they fail on rc.1 by design until #1052 resolves
        expect("LC1 PATCH requests on lb-2 by the end of phase 1 == 4 (latch on the 5th check)", n1 == 4, "%d by p1end, %d in total" % (n1, len(patches)))
        dn2 = [r for r in L2 if r["t"] <= tp1 and r["ready"][0] == "False" and r["ready"][1] == "DriftNotConverging"]
        expect("LC2 lb-2 Ready=False/DriftNotConverging seen in phase 1 (spec ~+650 s)", bool(dn2), ("first +%.0f s" % (dn2[0]["t"] - ta)) if dn2 else "never")
        nu2 = sum(ev_count(e) for e in evs["final"] if ev_name(e) == LB2 and e.get("type") == "Warning" and e.get("reason") == "ResourceUpdated" and ev_msg(e).startswith(M_NOTUPD))
        if cls == "fixed":
            nd2 = sum(ev_count(e) for e in evs["final"] if ev_name(e) == LB2 and e.get("type") == "Warning" and e.get("reason") == "DriftNotConverging" and ev_msg(e).startswith(M_NOTUPD))
            expect("LC3 (>= 1.8.1, #1053) exactly 1 Warning/DriftNotConverging event on lb-2 with message starting %r AND 0 Warning/ResourceUpdated events with that prefix" % M_NOTUPD, nd2 == 1 and nu2 == 0, "DriftNotConverging %d, ResourceUpdated %d" % (nd2, nu2))
        else:
            expect("LC3 exactly 1 Warning/ResourceUpdated event on lb-2 with message starting %r" % M_NOTUPD, nu2 == 1, nu2)
        # LC5: the drift budget N (5), read from three channels. LC5c (governing) = first lb-2 DriftNotConverging snapshot message;
        # LC5a = the same snapshot's drift-repeats annotation; LC5e = the earliest latch event text (may carry no count after #1053).
        # With LC1 it tells a correct #1052 fix (LC1 4, N 5) from a raised budget (LC1 4, N > 5); rc.1/rc.2: LC1 2, N 5.
        got = {}
        fs = next((r for r in L2 if r["ready"] == ["False", "DriftNotConverging"]), None)
        mc = re.search(r"reported on (\d+) consecutive checks", fs["rmsg"]) if fs else None
        if not fs: failed("LC5c no DriftNotConverging snapshot of lb-2")
        elif not mc: failed("LC5c N not parseable from rmsg %r" % fs["rmsg"][:160])
        else:
            got["c"] = int(mc.group(1)); expect("LC5c (governing) first lb-2 DriftNotConverging snapshot says 'reported on N consecutive checks', N == 5 (fails only on a raised-budget fix)", got["c"] == 5, "N=%d" % got["c"])
        ar = fs.get("ann_rep") if fs else None
        if not fs: pass
        elif "ann_rep" not in fs or ar is None: failed("LC5a krateo.io/drift-repeats absent from the first DriftNotConverging snapshot (older run or annotation gone)")
        else:
            try:
                got["a"] = int(ar); expect("LC5a drift-repeats annotation on that snapshot == 5", got["a"] == 5, "annotation=%s" % ar)
            except ValueError: failed("LC5a drift-repeats not an integer: %r" % ar)
        def ev_time(e): return e.get("eventTime") or e.get("lastTimestamp") or e.get("firstTimestamp") or (e.get("metadata") or {}).get("creationTimestamp") or ""
        lat = sorted((e for e in evs["final"] if ev_name(e) == LB2 and e.get("type") == "Warning" and e.get("reason") in ("ResourceUpdated", "DriftNotConverging") and ev_msg(e).startswith(M_NOTUPD)), key=ev_time)
        me = re.search(r"differed for (\d+) consecutive checks", ev_msg(lat[0])) if lat else None
        if not me: print("  info: LC5e NOT AVAILABLE (event carries no count; expected after #1053)")
        else:
            got["e"] = int(me.group(1)); expect("LC5e earliest latch event on lb-2 'differed for N consecutive checks', N == 5", got["e"] == 5, "N=%d" % got["e"])
        if len(got) >= 2 and len(set(got.values())) > 1:
            expect("LC5 channels disagree: " + " ".join("%s=%d" % kv for kv in sorted(got.items())), False, "FAIL")
        print("  info: LC1 PATCH count by p1end = %d beside LC5 channels %s (correct fix 4/5; raised budget 4/N>5; rc.1/rc.2 2/5)" % (n1, dict(sorted(got.items()))))
        dn_all = [r for r in L2 if r["ready"][0] == "False" and r["ready"][1] == "DriftNotConverging"]
        if dn_all:
            late = [t for t in patches if t > dn_all[0]["t"]]
            expect("LC4 no PATCH on lb-2 after the first DriftNotConverging snapshot", not late, "%d late of %d" % (len(late), len(patches)))
        else: expect("LC4 no PATCH on lb-2 after the first DriftNotConverging snapshot (needs one to exist)", False, "no DriftNotConverging snapshot")
    else: failed("lb-2 snapshots or p1end marker missing")
    # ---- arm 5: lb-3 settles by itself, lb-4 ignores writes until T4 (does post-write counting harm a converging vendor?)
    fix1052 = os.environ.get("FIX1052") or meta.get("fix1052") or "0"
    pre = cls in ("before", "fixed") or fix1052 == "1"   # fixed (>= 1.8.1) carries the #1052 fix: pre column automatically, no env
    col = ("pre (>= 1.8.1, #1052 fixed, no env)" if cls == "fixed" else "pre (1.7.0 / FIX1052=1)") if pre else "post-write counts (FIX1052=%s)" % fix1052
    print("-- arm 5 column: %s" % col)
    L3 = [r for r in by[LB3] if r.get("present") and "error" not in r]; L4 = [r for r in by[LB4] if r.get("present") and "error" not in r]
    L3p = [r for r in L3 if r["t"] <= tp1]; L4p = [r for r in L4 if r["t"] <= tp1]
    if not L3p or not L4p: failed("arm 5: lb-3 / lb-4 not present in phase 1 (CV1-CV7 not evaluated)")
    else:
        l3 = L3p[-1]
        expect("CV1 lb-3 Ready=True/Available at the last phase-1 snapshot", l3["ready"] == ["True", "Available"], l3["ready"])
        if "ann_sig" not in l3: failed("CV2 annotation fields missing from lb-3 snapshots")
        else: expect("CV2 lb-3 drift-signature and drift-repeats annotations absent at the last phase-1 snapshot", not l3["ann_sig"] and l3["ann_rep"] is None, "signature=%s repeats=%s" % (l3["ann_sig"], l3["ann_rep"]))
        dn3 = [r for r in L3p if r["ready"] == ["False", "DriftNotConverging"]]
        expect("CV3 lb-3 Ready=False/DriftNotConverging seen in phase 1: %s" % ("no" if pre else "yes"), (not dn3) if pre else bool(dn3), ("first +%.0f s" % (dn3[0]["t"] - ta)) if dn3 else "never")
        p4 = [r for r in reqs if kind_of(r["p"]) == LB4 and r["m"] == "PATCH"]
        if any("applied" not in r["meta"] for r in p4): failed("CV4/CV6 lb-4 PATCH lines lack ##meta applied= (fake log not from the arm-5 fake)")
        else:
            app = [r for r in p4 if r["meta"]["applied"] == "1"]
            ages = ["%s:%s" % (r["meta"]["applied"], r["meta"].get("age")) for r in p4]
            expect("CV4 lb-4 PATCHes applied (at or after T4): %s" % ("0 (HARM)" if not pre else ">= 1"), (len(app) == 0) if not pre else (len(app) >= 1), "%d applied; per PATCH applied:age %s" % (len(app), ages))
            expect("CV6 lb-4 total PATCH count: %s" % ("2" if not pre else "3 or 4"), (len(p4) == 2) if not pre else (3 <= len(p4) <= 4), len(p4))
        l4 = L4p[-1]
        want5 = ["True", "Available"] if pre else ["False", "DriftNotConverging"]
        expect("CV5 lb-4 last phase-1 snapshot Ready=%s/%s" % tuple(want5), l4["ready"] == want5, l4["ready"])
        g4 = [r.get("gen") for r in L4p]
        if any(g is None for g in g4): failed("CV7 lb-4 metadata.generation unreadable in some phase-1 snapshot")
        else: expect("CV7 lb-4 generation constant (1) through phase 1", set(g4) == {1}, sorted(set(g4)))
        print("  info: lb-3 phase-1 generations %s; lb-3 sequence / lb-4 sequence are in the table above" % sorted({r.get("gen") for r in L3p}, key=str))
    # ---- arm 6: DeployKey dk-1, NO update verb, compareScope identifiersAndStatus; title edited in phase 2 (oasgen #1050 blind spot / SpecChange detector)
    print("-- arm 6: DeployKey dk-1 (column: %s)" % ("fixed (>= 1.8.1)" if cls == "fixed" else "blind spot (<= 1.8.0)"))
    D1 = [r for r in snaps if r["name"] == DK and r.get("present") and "error" not in r]
    D1p = [r for r in D1 if r["t"] <= tp1]; D1q = [r for r in D1 if r["t"] > te]
    if not D1:
        failed("arm 6: no present dk-1 snapshot (run predates arm 6, or dk-1 never appeared); DK0, DK-instrument and the arm-6 predictions NOT evaluated")
    elif not D1p or not D1q: failed("arm 6: dk-1 lacks snapshots in phase 1 or phase 2")
    else:
        print("  dk-1:")
        for t, k in seq([r for r in snaps if r["name"] == DK]): print("    +%5.0f  %s" % (t - ta, k))
        last = D1q[-1]
        print("    last rmsg=%r smsg=%r gen=%s obsgen=%s (present in CR: %s) ready-condition observedGeneration=%s id=%s" % (last["rmsg"], last["smsg"], last["gen"], last.get("obsgen"), last.get("has_obsgen"), last.get("rogen"), last["id"]))
        expect("DK0 dk-1 Ready=True/Available at the last phase-1 snapshot", D1p[-1]["ready"] == ["True", "Available"], D1p[-1]["ready"])
        g1, g2 = D1p[-1].get("gen"), [r.get("gen") for r in D1q]
        if g1 is None or any(g is None for g in g2): failed("DK-instrument dk-1 metadata.generation unreadable")
        else: expect("DK-instrument dk-1 generation rises 1 -> 2 at the edit", g1 == 1 and 2 in g2, "last p1 %s, phase-2 generations %s" % (g1, sorted(set(g2))))
        keyreq = [r for r in reqs if kind_of(r["p"]) == DK]
        bad_m = [r for r in keyreq if r["m"] not in ("POST", "GET")]
        wr = [r for r in keyreq if r["m"] in ("PATCH", "PUT")]
        sc = [r for r in D1 if (r["ready"][1] or "").startswith("SpecChange")]
        print("  info: /keys requests %s" % dict(Counter(r["m"] for r in keyreq)))
        if not keyreq: failed("arm 6: no /keys request in the fake log (the fake never saw dk-1)")
        if cls != "fixed":
            expect("DK1 (<= 1.8.0, blind spot) Ready stays True/Available at the last phase-2 snapshot (the edit is silently dropped)", last["ready"] == ["True", "Available"], last["ready"])
            expect("DK2 (<= 1.8.0) 0 requests other than POST/GET to /keys", len(bad_m) == 0, "%d %s" % (len(bad_m), sorted({(r["m"], r["code"]) for r in bad_m})))
            expect("DK3 (<= 1.8.0) 0 SpecChange* reasons in any dk-1 snapshot", not sc, "%d" % len(sc))
        else:
            expect("DK1 (>= 1.8.1) last phase-2 snapshot Ready=False/SpecChangeNoUpdateVerb", last["ready"] == ["False", "SpecChangeNoUpdateVerb"], last["ready"])
            expect("DK1b (>= 1.8.1) that condition message contains 'spec.title'", "spec.title" in last["rmsg"], last["rmsg"])
            und = [r for r in D1 if r["ready"][1] == "UpdateNotDeclared"]
            unev = sum(v for (t, r), v in ev_tab(evs["final"], DK).items() if r == "UpdateNotDeclared")
            expect("DK2 (>= 1.8.1) never UpdateNotDeclared on dk-1 (snapshots and events)", not und and unev == 0, "snapshots %d events %d" % (len(und), unev))
            expect("DK3 (>= 1.8.1) 0 PATCH/PUT requests to /keys", len(wr) == 0, len(wr))
            if not last.get("has_obsgen"): failed("DK4 status.observedGeneration absent from the dk-1 CR (cannot test that the stamp does not advance)")
            else: expect("DK4 (>= 1.8.1) status.observedGeneration stays below metadata.generation after the edit", (last.get("obsgen") or 0) < (last.get("gen") or 0), "obsgen=%s gen=%s" % (last.get("obsgen"), last.get("gen")))
    # ---- E1066 (added 2026-12-02): the duplicate Normal/ResourceUpdated event next to Normal/UpdatedExternalResource, per Label
    c182 = is182(ver)
    print("-- E1066: Label update events vs PATCH count (column: %s)" % ("182: ResourceUpdated == 0, UpdatedExternalResource == PATCH" if c182 else "<= 1.8.1: ResourceUpdated == PATCH (duplicate present)"))
    for nm in (LB, LB2, LB3, LB4):
        if not [r for r in by[nm] if r.get("present")]: failed("E1066 no present snapshot of %s" % nm); continue
        tab = ev_tab(evs["final"], nm); npatch = n_req(nm, ("PATCH",))
        ru, ue = tab.get(("Normal", "ResourceUpdated"), 0), tab.get(("Normal", "UpdatedExternalResource"), 0)
        if not evs["final"]: failed("E1066 events-final empty"); continue
        if c182:
            expect("E1066 %s Normal/ResourceUpdated == 0 and Normal/UpdatedExternalResource == PATCH count" % nm, ru == 0 and ue == npatch, "ResourceUpdated %d, UpdatedExternalResource %d, PATCH %d" % (ru, ue, npatch))
            if nm == LB2: expect("E1066b lb-2 PATCH count == 4", npatch == 4, npatch)
        else:
            expect("E1066 %s Normal/ResourceUpdated == PATCH count (duplicate present)" % nm, ru == npatch, "ResourceUpdated %d, UpdatedExternalResource %d, PATCH %d" % (ru, ue, npatch))
    # ---- arm 7: RepoContent rc-content / rc-msg, Workflow wf-1 (oasgen 1.8.2: SpecChangeUnconfirmable, false-VOID fix)
    print("-- arm 7: RepoContent rc-content, rc-msg and Workflow wf-1 (column: %s)" % ("182 (>= 1.8.2)" if c182 else "<= 1.8.1 (feature absent)"))
    def pres(n): return [r for r in snaps if r["name"] == n and r.get("present") and "error" not in r]
    Rc, Rm, Wf = pres(RC1), pres(RC2), pres(WF)
    if not (Rc and Rm and Wf):
        failed("arm 7: no present snapshot of %s (run predates arm 7, or the CR never appeared); RC0-RC2 and WF1 NOT evaluated" % ", ".join(n for n, x in ((RC1, Rc), (RC2, Rm), (WF, Wf)) if not x))
    elif "p1end" not in markers:
        failed("arm 7: p1end marker absent")
    else:
        p1e = parse_ts(markers["p1end"])
        def pq(n, new): # (puts, label) for one RepoContent path; new = after the edit
            return [r for r in reqs if kind_of(r["p"]) == n and r["m"] == "PUT" and ((parse_ts(r["ts"]) > te) if new else (parse_ts(r["ts"]) <= p1e))]
        for n, rs in ((RC1, Rc), (RC2, Rm)):
            p1 = [r for r in rs if r["t"] <= tp1]
            if not p1: failed("RC0 %s has no phase-1 snapshot" % n)
            else: expect("RC0 %s Ready=True/Available at the last phase-1 snapshot" % n, p1[-1]["ready"] == ["True", "Available"], p1[-1]["ready"])
            expect("RC0 %s exactly 1 contents PUT in phase 1 (the create)" % n, len(pq(n, False)) == 1, len(pq(n, False)))
        if not [r for r in reqs if kind_of(r["p"]) in (RC1, RC2)]: failed("arm 7: no /contents request in the fake log (the fake never saw the RepoContent CRs)")
        evc = lambda n, reasons: [e for e in evs["final"] if ev_name(e) == n and e.get("reason") in reasons]
        sc3 = ("SpecChangeUnconfirmable", "SpecChangeOutsideCompareScope", "SpecChangeNoUpdateVerb")
        # RC1 control
        pu = pq(RC1, True); Rc2 = [r for r in Rc if r["t"] > te]
        expect("RC1 rc-content exactly 1 contents PUT after the edit", len(pu) == 1, len(pu))
        expect("RC1 that PUT carries content == the new base64 (ZWRpdGVkIGNvbnRlbnQK)", len(pu) == 1 and pu[0]["meta"].get("content") == "ZWRpdGVkIGNvbnRlbnQK", [r["meta"].get("content") for r in pu])
        expect("RC1 rc-content 0 events with reason SpecChangeUnconfirmable / SpecChangeOutsideCompareScope / SpecChangeNoUpdateVerb", not evc(RC1, sc3), sorted({(e.get("reason"), ev_count(e)) for e in evc(RC1, sc3)}))
        if not Rc2: failed("RC1 rc-content has no phase-2 snapshot")
        else: expect("RC1 rc-content Ready=True/Available at the last phase-2 snapshot", Rc2[-1]["ready"] == ["True", "Available"], Rc2[-1]["ready"])
        # RC2
        pm = pq(RC2, True); Rm2 = [r for r in Rm if r["t"] > te]
        expect("RC2 rc-msg exactly 1 contents PUT after the edit, ##meta message == 'kog edited message' (the edit WAS sent)", len(pm) == 1 and pm[0]["meta"].get("message") == "kog edited message", [r["meta"].get("message") for r in pm])
        unc = [e for e in evc(RC2, ("SpecChangeUnconfirmable",))]
        if c182:
            # RC2 re-registered 2026-12-02 (after the 1.8.2-rc.2 run): see run.sh ARM 7 header
            if is182rc(ver):   # the code existed on 1.8.2-rc.N: still an expectation
                expect("RC2b rc-msg 0 events with reason SpecChangeUnconfirmable (whole run; the reason is removed from 1.8.2 final)", not unc, [(e.get("type"), ev_count(e), ev_msg(e)[:120]) for e in unc])
            else:   # plain >= 1.8.2 (2026-12-02, arm 8): the literal is gone from the binary (oasgen PR #1075), so 0 is true for a working build and a dead instrument alike
                print("  info: RC2b rc-msg SpecChangeUnconfirmable events (whole run) = %d [INFO only, not an expectation on plain >= 1.8.2: the reason no longer exists; arm 8 RD0-RD4 replaces it]" % len(unc))
            if not Rm2: failed("RC2 rc-msg has no phase-2 snapshot")
            else:
                badr = sorted({tuple(r["ready"]) for r in Rm2 if r["ready"][0] == "False" and r["ready"][1] != "Updating"})
                expect("RC2c rc-msg no phase-2 snapshot Ready=False with a reason other than 'Updating' (the write transient is tolerated)", not badr, badr)
                expect("RC2c rc-msg the LAST phase-2 snapshot is Ready=True/Available", Rm2[-1]["ready"] == ["True", "Available"], Rm2[-1]["ready"])
                print("  info: RC2c phase-2 Ready states seen: %s" % sorted({tuple(r["ready"]) for r in Rm2}))
                expect("RC2d rc-msg 0 snapshots with reason SpecChangeOutsideCompareScope", not [r for r in Rm if r["ready"][1] == "SpecChangeOutsideCompareScope"], len([r for r in Rm if r["ready"][1] == "SpecChangeOutsideCompareScope"]))
            def _evt(e):
                z = e.get("eventTime") or e.get("lastTimestamp") or e.get("firstTimestamp") or (e.get("metadata") or {}).get("creationTimestamp") or ""
                import datetime
                try: return datetime.datetime.strptime(z.split(".")[0].rstrip("Z"), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc).timestamp()
                except ValueError: return None
            aft = [e for e in evs["final"] if ev_name(e) == RC2 and (_evt(e) or 0) >= int(te)]  # event stamps have 1 s resolution: compare against the edit second, not the fraction
            if not evs["final"]: failed("RC2e events-final empty")
            elif [e for e in evs["final"] if ev_name(e) == RC2 and _evt(e) is None]: failed("RC2e an rc-msg event has no parsable time (instrument)")
            else:
                wa = [e for e in aft if e.get("type") == "Warning"]
                expect("RC2e rc-msg 0 Warning events (any reason) created after the edit", not wa, sorted({(e.get("reason"), ev_count(e), ev_msg(e)[:100]) for e in wa}))
                print("  info: RC2e rc-msg events after the edit: %d, distinct (type, reason, message): %d %s" % (len(aft), len({(e.get("type"), e.get("reason"), ev_msg(e)) for e in aft}), sorted({(e.get("type"), e.get("reason")) for e in aft})))
        else:
            expect("RC2 (<= 1.8.1) rc-msg 0 SpecChangeUnconfirmable events (feature absent before 1.8.2)", not unc, len(unc))
        # WF1
        W1 = [r for r in Wf if r["t"] <= tp1]; W2 = [r for r in Wf if r["t"] > te]
        if not W1 or not W2: failed("WF1 wf-1 lacks snapshots in phase 1 or 2")
        else:
            expect("WF1 wf-1 Ready=True/Available at the last phase-1 snapshot", W1[-1]["ready"] == ["True", "Available"], W1[-1]["ready"])
            expect("WF1 wf-1 Ready=True/Available at the last phase-2 snapshot (the edit does not disturb it)", W2[-1]["ready"] == ["True", "Available"], W2[-1]["ready"])
        wl = logs.get(("final", "workflow"))
        if wl is None:
            try: wl = open(os.path.join(out, "rdc-final-workflow.log"), errors="replace").read()
            except Exception as e: failed("WF1 rdc-final-workflow.log unreadable: %s" % e); wl = None
        if wl is not None:
            after, unparsed = [], 0
            for ln in wl.splitlines():
                mt = re.match(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?Z\s", ln)
                if not mt: unparsed += 1; continue
                try: tl = parse_ts(mt.group(1) + ((mt.group(2) or ".0") + "000000")[:7] + "Z")
                except Exception: unparsed += 1; continue
                if tl >= te: after.append(ln)
            if not after: failed("WF1 workflow controller log has 0 timestamped lines after the edit (%d unparsed): cannot read an absence" % unparsed)
            else:
                bad = [l for l in after if "unreadable instrument" in l]
                expect("WF1 workflow controller log after the edit has 0 lines containing 'unreadable instrument' (%s)" % ("false-VOID fix, rc.2; presence = regression" if c182 else "string absent before 1.8.2"), not bad, "%d of %d lines after the edit%s" % (len(bad), len(after), (": " + bad[0][:200]) if bad else ""))
        g2 = [r for r in reqs if r["m"] == "GET" and "/actions/workflows/1002" in r["p"] and parse_ts(r["ts"]) > te]
        if not g2: failed("WF1 instrument: 0 GETs on workflows/1002 after the edit (the edit was never observed)")
        else: print("  info: WF1 GET count on workflows/1002 after the edit = %d (instrument OK: the edit was observed)" % len(g2))
        print("  info: contents requests after the edit rc-content %s, rc-msg %s; wf-1 sequence:" % (dict(Counter(r["m"] for r in reqs if kind_of(r["p"]) == RC1 and parse_ts(r["ts"]) > te)), dict(Counter(r["m"] for r in reqs if kind_of(r["p"]) == RC2 and parse_ts(r["ts"]) > te))))
        for t, k in seq([r for r in snaps if r["name"] == WF]): print("    +%5.0f  %s" % (t - ta, k))
        for n in (RC1, RC2):
            print("  %s events final: %s" % (n, dict(("%s/%s" % k, v) for k, v in sorted(ev_tab(evs["final"], n).items(), key=lambda x: str(x))) or "-"))
    # ---- arm 8 (added 2026-12-02): rc-down edited while the repocontent controller is down (run.sh ARM 8)
    print("-- arm 8: rc-down (RepoContent) edited while its controller is down (column: %s)" % ("1.8.2-rc.N (adopted)" if is182rc(ver) else ("plain >= 1.8.2 (un-adopted path)" if c182 else "<= 1.8.1")))
    RDN, OLDM, NEWM, NEWC = "rc-down", "kog create down", "kog edited while down", "ZWRpdGVkIGRvd24K"
    rds = [r for r in snaps if r["name"] == RDN and r.get("present") and "error" not in r]
    def _ann(r):
        try:
            a = json.loads(r.get("ann_asd") or "")
            return a if isinstance(a, dict) else None
        except Exception: return None
    if not rds:
        failed("arm 8: no present snapshot of %s (run predates arm 8, or the CR never appeared); RD0-RD4 NOT evaluated" % RDN)
    elif not c182:
        if any(r.get("ann_asd") for r in rds): failed("arm 8: annotation krateo.io/applied-spec-digest IS present on %s but arm 8 has no pre-registered column for <= 1.8.1; RD0-RD4 NOT evaluated" % ver)
        else: failed("arm 8: no applied-spec-digest annotation (feature absent on %s); RD0-RD4 NOT evaluated" % ver)
    elif meta.get("p8_status") != "done":
        failed("arm 8 did not complete (meta p8_status=%s, p8_down_ok=%s, p8_up_ok=%s); RD0-RD4 NOT evaluated" % (meta.get("p8_status"), meta.get("p8_down_ok"), meta.get("p8_up_ok")))
    else:
        try:
            t_edit, t_up, t_c, t_end = (float(meta[k]) for k in ("p8_edit_t", "p8_up_t", "p8_content_t", "p8_end_t"))
        except Exception as e:
            failed("arm 8: meta timestamps unreadable: %s" % e); t_edit = None
        try:
            r8, _m8 = parse_fake(os.path.join(out, "fake-arm8.log")); ev8 = json.load(open(os.path.join(out, "events-arm8.json")))["items"]
            if not r8 or not ev8: raise ValueError("fake-arm8.log or events-arm8.json empty")
        except Exception as e:
            failed("arm 8: fake-arm8.log / events-arm8.json unreadable: %s" % e); t_edit = None
        if t_edit is not None:
            dOld, dNew = dig(OLDM), dig(NEWM)
            print("  digests: digest(%r) = %s, digest(%r) = %s" % (OLDM, dOld, NEWM, dNew))
            pre = [r for r in rds if r.get("phase") == "p8pre"]
            win = [r for r in rds if t_edit <= r["t"] < t_c]
            wspec = [r for r in win if r.get("spec_msg") != NEWM]
            apre = _ann(pre[-1]) if pre else None
            ok = True
            if not apre or apre.get("message") != dOld:
                failed("arm 8 instrument: pre snapshot annotation missing or its message digest != digest(%r) (observed %s)" % (OLDM, (apre or {}).get("message"))); ok = False
            if not win or wspec:
                failed("arm 8 instrument: %d window snapshots, %d of them without spec.message == %r (the edit did not land)" % (len(win), len(wspec), NEWM)); ok = False
            if any(_ann(r) is None for r in win):
                failed("arm 8 instrument: a window snapshot has no parsable applied-spec-digest annotation"); ok = False
            print("  window: T_edit..T_c, %d snapshots; controller back at +%.0f s, content edit at +%.0f s after T_edit; pre annotation %s" % (len(win), t_up - t_edit, t_c - t_edit, (pre[-1].get("ann_asd") if pre else None)))
            puts0 = [r for r in r8 if kind_of(r["p"]) == RDN and r["m"] == "PUT" and t_edit < parse_ts(r["ts"]) < t_c]
            exercised = meta.get("p8_down_ok") == "1" and not puts0 and (t_c - t_up) >= 400
            if puts0: print("  RD0: path not exercised (restart issued an Update): %d contents PUT(s) on kog/down.txt between T_edit and T_c: %s" % (len(puts0), [r["meta"].get("message") for r in puts0]))
            elif meta.get("p8_down_ok") != "1": print("  RD0: path not exercised (controller not provably down at the edit)")
            elif (t_c - t_up) < 400: print("  RD0: window %.0f s < 400 s" % (t_c - t_up))
            else: print("  RD0: 0 contents PUTs on kog/down.txt between T_edit and T_c; the un-adopted path WAS reached (window %.0f s)" % (t_c - t_up))
            sc = [e for e in ev8 if ev_name(e) == RDN and str(e.get("reason") or "").startswith("SpecChange")]
            badr = sorted({tuple(r["ready"]) for r in rds if r["ready"][0] == "False" and r["ready"][1] != "Updating"})
            obs = sorted({(_ann(r) or {}).get("message") for r in win})
            if not (ok and exercised):
                for lab in (("RD1", "RD2", "RD3") if not is182rc(ver) else ("RD1", "RD2")):
                    failed("%s not evaluated: path not exercised or instrument failed (see the RD0 and instrument lines above)" % lab)
            elif is182rc(ver):
                uc = [e for e in sc if e.get("reason") == "SpecChangeUnconfirmable"]
                expect("RD1 (rc.N) rc-down exactly 1 SpecChangeUnconfirmable event, no other SpecChange* reason, Ready never False except 'Updating'", len(uc) == 1 and len(sc) == 1 and not badr, "SpecChange* %s, Ready False reasons %s" % (sorted({(e.get("reason"), ev_count(e)) for e in sc}), badr))
                wl = [r for r in win if r["t"] >= t_up + 45]   # the controller was down for the earlier snapshots; give the restart Observe 45 s to adopt
                expect("RD2 (rc.N, adopted) every window snapshot from 45 s after the controller is back has message digest == digest(%r)" % NEWM, bool(wl) and all(_ann(r).get("message") == dNew for r in wl), "observed %s over %d snapshots" % (sorted({_ann(r).get("message") for r in wl}), len(wl)))
                print("  info: RD3 not evaluated on rc.N (adoption changes the annotation once)")
            else:
                # RD1 scope fix (2026-12-02): arm 8's window only, T_edit..p8_end_t (was: the whole run, which caught rc-down's phase-1 Creating)
                import datetime
                def _evt8(e):
                    z = e.get("eventTime") or e.get("lastTimestamp") or e.get("firstTimestamp") or (e.get("metadata") or {}).get("creationTimestamp") or ""
                    try: return datetime.datetime.strptime(z.split(".")[0].rstrip("Z"), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc).timestamp()
                    except ValueError: return None
                if meta.get("p8_edit_t") in (None, "") or meta.get("p8_end_t") in (None, ""):
                    failed("RD1 instrument: p8_edit_t or p8_end_t missing from meta.txt")
                elif [e for e in sc if _evt8(e) is None]:
                    failed("RD1 instrument: a SpecChange* event has no parsable time")
                else:
                    sc1 = [e for e in sc if _evt8(e) >= int(t_edit)]
                    r1 = [r for r in rds if t_edit <= r["t"] <= t_end]
                    badr1 = sorted({tuple(r["ready"]) for r in r1 if r["ready"][0] == "False" and r["ready"][1] != "Updating"})
                    print("  info: RD1 rc-down Ready states seen BEFORE p8_edit_t (not judged): %s" % sorted({tuple(r["ready"]) for r in rds if r["t"] < t_edit}))
                    expect("RD1 rc-down 0 events with reason SpecChange* (created at or after T_edit), Ready never False except 'Updating' (T_edit..arm-8 end)", not sc1 and not badr1, "SpecChange* %s, Ready False reasons %s" % (sorted({(e.get("reason"), ev_count(e)) for e in sc1}), badr1))
                expect("RD2 every snapshot T_edit..T_c: message digest == digest(%r) = %s and != digest(%r) = %s" % (OLDM, dOld, NEWM, dNew), all(_ann(r).get("message") == dOld for r in win), "observed %s over %d snapshots" % (obs, len(win)))
                raws = {r.get("ann_asd") for r in win} | {pre[-1].get("ann_asd")}
                expect("RD3 annotation never changes across the window (>= 2 resyncs) and equals the pre value", len(raws) == 1, "%d distinct values: %s" % (len(raws), sorted(raws)))
            # RD4 (closure), evaluated whenever the arm completed
            pc = [r for r in r8 if kind_of(r["p"]) == RDN and r["m"] == "PUT" and parse_ts(r["ts"]) > t_c]
            expect("RD4 exactly 1 contents PUT on kog/down.txt after T_c with ##meta message == %r and content == %s" % (NEWM, NEWC), len(pc) == 1 and pc[0]["meta"].get("message") == NEWM and pc[0]["meta"].get("content") == NEWC, [(r["meta"].get("message"), r["meta"].get("content")) for r in pc])
            post = [r for r in rds if r["t"] > t_c]
            if not post: failed("RD4 instrument: no rc-down snapshot after T_c")
            elif any(_ann(r) is None for r in post): failed("RD4 instrument: a post-T_c snapshot has no parsable annotation")
            else:
                hit = [r for r in post if _ann(r).get("message") == dNew and r["t"] - t_c <= 125]
                expect("RD4 within 120 s of T_c the annotation message digest == digest(%r) (and in the last snapshot)" % NEWM, bool(hit) and _ann(post[-1]).get("message") == dNew, "first match +%s s, last %s" % (("%.0f" % (hit[0]["t"] - t_c)) if hit else "none", _ann(post[-1]).get("message")))
    print("RESULT: %d/%d expectations pass%s" % (sum(1 for x in res if x), len(res), "" if all(res) else " (SOME FAILED, see above)"))
    return 0 if res and all(res) else 1

if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "rec": cmd_rec(sys.argv[2:])
    elif cmd == "report": sys.exit(cmd_report(sys.argv[2:]))
    else: print("unknown subcommand"); sys.exit(2)

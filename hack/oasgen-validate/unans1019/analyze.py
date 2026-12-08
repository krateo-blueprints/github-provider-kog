# analyze.py for the unans1019 harness (report takes OUTDIR MODE, MODE before|after|unans; unans = runtime >= v1.41.0, CreateOutcomeUnanswerable). Subcommands:
#   rec PHASE T NAME KIND MODE   (MODE obj|gone|err; obj/err read stdin) -> prints one JSON line
#   logs LOGFILE OBJECT          -> parser self-check: Starting. lines, escalation lines for OBJECT
#   events EVENTSFILE NAME       -> parser self-check: reasons per object NAME
#   report OUTDIR                -> the summary with EXPECT lines
import json, sys, os

BOUND = "15m0s"
CRS = (("Issue", "u-issue", "issue"), ("Milestone", "u-milestone", "milestone"), ("Label", "u-label", "label"))
NS = "krateo-system"
M_ESC, M_WAIT = "create outcome escalated", "deletion waiting on create outcome"
ANN4 = ("pending", "succeeded", "failed", "not-requested")
NEVER = "and never will"
R_UNK, R_UNRES, R_WAIT, R_KEPT = "CreateOutcomeUnknown", "CreateOutcomeUnresolved", "DeletionWaitsOnCreateOutcome", "ExternalResourceKeptExistenceUnanswerable"
R_UNANS = "CreateOutcomeUnanswerable"
R_DND = "DeleteNotDeclared"

def parse_log(path):
    """returns (lines_total, parsed list of dicts) or raises"""
    out, n = [], 0
    with open(path, errors="replace") as f:
        for ln in f:
            ln = ln.rstrip("\n")
            if not ln.strip():
                continue
            n += 1
            i = ln.find("{")
            if i < 0:
                continue
            try:
                o = json.loads(ln[i:])
            except Exception:
                continue
            if isinstance(o, dict):
                out.append(o)
    return n, out

def starting(parsed):
    return [o for o in parsed if o.get("msg") == "Starting."]

def esc_lines(parsed, obj, msg):
    return [o for o in parsed if o.get("msg") == msg and o.get("object") == obj]

def load_events(path):
    d = json.load(open(path))
    items = d.get("items")
    if not isinstance(items, list):
        raise ValueError("no items list")
    return items

def ev_name(e):
    o = e.get("involvedObject") or e.get("regarding") or {}
    return o.get("name")

def ev_count(e):
    return e.get("count") or (e.get("series") or {}).get("count") or 1

def ev_matches(items, name, reason, typ=None):
    m = [e for e in items if ev_name(e) == name and e.get("reason") == reason and (typ is None or e.get("type") == typ)]
    return len(m), sum(ev_count(e) for e in m)

def cmd_rec(a):
    phase, t, name, kind, mode = a
    base = {"phase": phase, "t": float(t), "name": name, "kind": kind}
    raw = sys.stdin.read() if mode in ("obj", "err") else ""
    if mode == "gone":
        base["present"] = False
    elif mode == "err":
        base["error"] = raw.strip()[:300]
    else:
        o = json.loads(raw)
        m = o["metadata"]; c = {x["type"]: x for x in (o.get("status") or {}).get("conditions", [])}
        r = c.get("Ready", {})
        base.update(present=True, ready_status=r.get("status"), reason=r.get("reason"), message=r.get("message") or "",
                    finalizers=m.get("finalizers") or [], deleting=bool(m.get("deletionTimestamp")),
                    ann=sorted(k.split("/")[-1] for k in (m.get("annotations") or {}) if "external-create" in k),
                    anns={x: (m.get("annotations") or {}).get("krateo.io/external-create-" + x) for x in ANN4})
    print(json.dumps(base))

def _pt(v):
    from datetime import datetime, timezone
    import re
    v = re.sub(r"(\.\d{6})\d+", r"\1", v.strip().replace("Z", "+00:00"))
    d = datetime.fromisoformat(v)
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)

def cmd_ann(a):
    """ann LABEL CHECK(check|print): stdin = kubectl get issues,milestones,labels -o json. Prints the four annotations per CR."""
    label, mode = a
    items = {i["metadata"]["name"]: i for i in json.load(sys.stdin)["items"]}
    bad = 0
    for kind, name, low in CRS:
        i = items.get(name)
        if i is None:
            print("  [%s] %s: MISSING" % (label, name)); bad += 1
            if mode == "check": print("PRECONDITION FAILED: %s absent at %s" % (name, label))
            continue
        an = i["metadata"].get("annotations") or {}
        v = {x: an.get("krateo.io/external-create-" + x) for x in ANN4}
        print("  [%s] %s: %s" % (label, name, " ".join("%s=%s" % (x, v[x]) for x in ANN4)))
        if mode != "check":
            continue
        try:
            if not v["pending"]:
                raise ValueError("pending missing")
            pp = _pt(v["pending"])
            for x in ("succeeded", "failed", "not-requested"):
                if v[x] and not _pt(v[x]) < pp:
                    raise ValueError("%s=%s not strictly earlier than pending=%s" % (x, v[x], v["pending"]))
        except Exception as e:
            bad += 1; print("PRECONDITION FAILED: %s %s (%s) at %s" % (name, v, e, label))
    return 1 if bad else 0

def cmd_logs(a):
    n, p = parse_log(a[0])
    print("lines %d parsed %d Starting. %d" % (n, len(p), len(starting(p))))
    for msg in (M_ESC, M_WAIT):
        for o in esc_lines(p, a[1], msg):
            print("  %s: object=%s reason=%s pendingAge=%s bound=%s" % (msg, o.get("object"), o.get("reason"), o.get("pendingAge"), o.get("bound")))
        print("  count %r for %s: %d" % (msg, a[1], len(esc_lines(p, a[1], msg))))

def cmd_events(a):
    items = load_events(a[0])
    print("items %d" % len(items))
    seen = {}
    for e in items:
        if ev_name(e) == a[1]:
            k = (e.get("type"), e.get("reason")); seen[k] = seen.get(k, 0) + 1
    for k, v in sorted(seen.items()):
        print("  %s %s x%d" % (k[0], k[1], v))
    for r in (R_UNRES, R_WAIT):
        print("  Warning %s: objects/count %s" % (r, ev_matches(items, a[1], r, "Warning")))

def seq_of(recs):
    s = []; first = {}
    for r in recs:
        if not r.get("present") or "error" in r:
            continue
        k = "%s/%s" % (r.get("ready_status"), r.get("reason"))
        if not s or s[-1] != k:
            s.append(k); first.setdefault(k, r["t"])
    return s, first

def cmd_report(a):
    out = a[0]; mode = a[1]
    if mode not in ("before", "after", "unans"):
        print("INSTRUMENT FAILED: unknown mode %r" % mode); return 1
    RU = R_UNANS if mode == "unans" else R_UNK   # the reason the unanswerable arms must report
    res = []
    def expect(label, ok):
        print("EXPECT %s: %s" % (label, "PASS" if ok else "FAIL")); res.append(ok)
    def failed(what):
        print("INSTRUMENT FAILED: %s" % what); res.append(False)
    snaps = []
    try:
        for ln in open(os.path.join(out, "snaps.jsonl")):
            if ln.strip():
                snaps.append(json.loads(ln))
    except Exception as e:
        failed("snaps.jsonl unreadable: %s" % e); return 1
    meta = {}
    for ln in open(os.path.join(out, "meta.txt")):
        if "=" in ln:
            k, v = ln.strip().split("=", 1); meta[k] = v
    t0 = float(meta.get("phase1_start", 0)); td = float(meta.get("delete_t", 0)); ta = float(meta.get("apply_t", t0))
    print("marker=%s apply_t=%s phase1_start=%s delete_t=%s" % (meta.get("marker"), meta.get("apply_t"), meta.get("phase1_start"), meta.get("delete_t")))
    pre_failed = False
    try:
        txt = open(os.path.join(out, "precond.txt")).read()
        print("-- precondition / annotation record (precond.txt)"); print(txt.rstrip())
        if "[after-apply]" not in txt or "[pre-phase1]" not in txt or "[end-p1]" not in txt:
            failed("precond.txt lacks one of after-apply / pre-phase1 / end-p1")
        if "PRECONDITION FAILED" in txt:
            pre_failed = True
            print("PRECONDITION FAILED SOMEWHERE: the whole run is UNINTERPRETABLE (the runtime does not enter the incomplete-create path)")
    except Exception as e:
        failed("precond.txt unreadable: %s" % e)
    errs = [r for r in snaps if "error" in r]
    try:
        fb = open(os.path.join(out, "forbidden.txt")).read()
        print("-- forbidden.txt (Milestone credential read, verified before phase 1)"); print(fb.rstrip())
        if "can-i milestone SA get secret: no" not in fb or (mode == "before" and "FORBIDDEN-SEEN" not in fb):
            failed("forbidden.txt lacks the can-i 'no' (or, BEFORE, a Forbidden seen in the controller log / CR status): Milestone arm not a real Forbidden")
        if mode in ("after", "unans") and "FORBIDDEN-SEEN" not in fb:
            print("  note: no Forbidden line was logged on this version (expected if the credential is no longer read); can-i 'no' stands as the evidence")
        if "can-i issue SA get secret: yes" not in fb:
            failed("forbidden.txt lacks the Issue can-i 'yes'")
    except Exception as e:
        failed("forbidden.txt unreadable: %s" % e)
    print("snapshot errors (not counted as gone): %d" % len(errs))
    for r in errs[:10]:
        print("  err %s %s %s" % (r["phase"], r["name"], r["error"][:160]))
    # logs/events instruments
    logs, evs, ok_log = {}, {}, {}
    for stage in ("p1", "final"):
        try:
            evs[stage] = load_events(os.path.join(out, "events-%s.json" % stage))
            if not evs[stage]:
                failed("events-%s.json has 0 items" % stage); evs[stage] = None
        except Exception as e:
            failed("events-%s.json unreadable: %s" % (stage, e)); evs[stage] = None
        for kind, name, low in CRS:
            p = os.path.join(out, "rdc-%s-%s.log" % (stage, low))
            try:
                n, parsed = parse_log(p)
                st = starting(parsed)
                if n == 0 or not st:
                    failed("%s empty or no parseable 'Starting.' line (lines %d, parsed %d)" % (os.path.basename(p), n, len(parsed)))
                    logs[(stage, low)] = None
                else:
                    logs[(stage, low)] = parsed
            except Exception as e:
                failed("%s unreadable: %s" % (os.path.basename(p), e)); logs[(stage, low)] = None
    print("\n== Starting. createOutcomeUnresolvedAfter per controller (expected 0, a JSON number)")
    for kind, name, low in CRS:
        p = logs.get(("final", low))
        if p is None:
            continue
        vals = [(o.get("createOutcomeUnresolvedAfter"), type(o.get("createOutcomeUnresolvedAfter")).__name__) for o in starting(p)]
        print("  %s: %s" % (low, vals))
        expect("%s Starting. createOutcomeUnresolvedAfter is number 0" % low,
               all(isinstance(v, (int, float)) and not isinstance(v, bool) and v == 0 for v, _ in vals))
    escalated = {}
    for kind, name, low in CRS:
        print("\n== %s %s" % (kind, name))
        mine = sorted([r for r in snaps if r["name"] == name], key=lambda r: r["t"])
        p1 = [r for r in mine if r["phase"] == "p1"]; p2 = [r for r in mine if r["phase"] == "p2"]
        okp1 = [r for r in p1 if r.get("present") and "error" not in r]
        if len(okp1) < 20:
            failed("%s phase 1 has %d usable snapshots (expected about 32)" % (name, len(okp1)))
        s1, f1 = seq_of(p1); s2, f2 = seq_of(p2); sa, _ = seq_of(mine)
        print("  phase 1 Ready sequence: %s" % s1)
        for k, v in f1.items(): print("    first seen %-50s +%ds after apply (+%ds after phase 1 start)" % (k, v - ta, v - t0))
        if kind == "Label":
            u = [v for k, v in f1.items() if R_UNRES in k]
            print("  Label seconds from apply to first %s: %s" % (R_UNRES, "%.0f" % (u[0] - ta) if u else "never in phase 1"))
        print("  phase 2 Ready sequence: %s" % s2)
        for k, v in f2.items(): print("    first seen %-50s +%ds after delete" % (k, v - td))
        last1 = okp1[-1] if okp1 else {}
        msg1 = last1.get("message") or ""
        print("  final phase-1 message[:120]: %s" % msg1[:120])
        gone = [r for r in p2 if r.get("present") is False]
        gsec = (gone[0]["t"] - td) if gone else None
        print("  gone after: %s" % ("%.0f s" % gsec if gsec is not None else "NOT gone within 300 s"))
        last2 = [r for r in p2 if r.get("present") and "error" not in r]
        L = logs.get(("final", low)); L1 = logs.get(("p1", low)); obj = "%s/%s" % (NS, name)
        E = evs.get("final"); E1 = evs.get("p1")
        for msg in (M_ESC, M_WAIT):
            for o in (esc_lines(L, obj, msg) if L else []):
                print("  LOG %s: object=%s reason=%s pendingAge=%s bound=%s" % (msg, o.get("object"), o.get("reason"), o.get("pendingAge"), o.get("bound")))
        nesc = len(esc_lines(L, obj, M_ESC)) if L else None
        nwait = len(esc_lines(L, obj, M_WAIT)) if L else None
        n1esc = len(esc_lines(L1, obj, M_ESC)) if L1 else None
        n1wait = len(esc_lines(L1, obj, M_WAIT)) if L1 else None
        print("  log lines (final): escalated %s, waiting %s; (phase1 only): escalated %s, waiting %s" % (nesc, nwait, n1esc, n1wait))
        if E:
            allfor = sum(1 for e in E if ev_name(e) == name)
            print("  events for object: %d; reasons: %s" % (allfor, sorted({(e.get('type'), e.get('reason')) for e in E if ev_name(e) == name})))
            if allfor == 0:
                failed("no events at all for %s in events-final.json, so 0 of any reason is not meaningful" % name)
        else:
            allfor = 0
        ev = {r: ev_matches(E, name, r, "Warning") if E else None for r in (R_UNRES, R_WAIT, R_KEPT)}
        print("  Warning events (objects, count sum): %s" % ev)
        if mode == "unans" and kind == "Issue":
            ev[R_DND] = ev_matches(E, name, R_DND, "Warning") if E else None
            print("  Warning %s (objects, count sum): %s" % (R_DND, ev[R_DND]))
        if kind == "Milestone" and mode == "before":
            bs = any(R_UNRES in x for x in s1); bw = any(R_WAIT in x for x in s2)
            expect("Milestone-unreadable Ready reaches %s in phase 1" % R_UNRES, bs)
            expect("Milestone-unreadable exactly 1 log line 'create outcome escalated' (final log)", nesc == 1)
            expect("Milestone-unreadable exactly 1 Warning event %s" % R_UNRES, ev[R_UNRES] == (1, 1))
            expect("Milestone-unreadable phase 2 Ready reaches %s" % R_WAIT, bw)
            expect("Milestone-unreadable exactly 1 log line 'deletion waiting on create outcome' (final log)", nwait == 1)
            expect("Milestone-unreadable exactly 1 Warning event %s" % R_WAIT, ev[R_WAIT] == (1, 1))
            fin = bool(last2) and "composition.krateo.io/finalizer" in (last2[-1].get("finalizers") or []) and not gone
            expect("Milestone-unreadable still present after 300 s with its finalizer", fin)
        elif kind in ("Issue", "Milestone"):
            if ("False/" + RU) not in s1:
                expect("%s Ready reaches %s in phase 1" % (kind, RU), False)
                after = []
            else:
                after = sa[sa.index("False/" + RU):] if ("False/" + RU) in sa else sa
            if mode == "unans":
                expect("%s never reports %s (that name is now only the answerable, re-checked state)" % (kind, R_UNK),
                       bool(okp1) and not any(R_UNK in x for x in sa))
            expect("%s Ready sequence after first %s has no %s / %s" % (kind, RU, R_UNRES, R_WAIT),
                   RU in "".join(s1) and not any(R_UNRES in x or R_WAIT in x for x in after))
            unk_i = next((n for n, r in enumerate(okp1) if r.get("reason") == RU), None)
            tail = okp1[unk_i:] if unk_i is not None else []
            no_never = [r for r in tail if NEVER not in (r.get("message") or "")]
            unk_no_never = [r for r in tail if r.get("reason") == RU and NEVER not in (r.get("message") or "")]
            print("  phase-1 snaps from first %s on: %d; without %r: %d; %s snaps without it: %d" % (RU, len(tail), NEVER, len(no_never), RU, len(unk_no_never)))
            expect("%s every phase-1 snap from the first %s on carries %r, 0 %s snaps without it" % (kind, RU, NEVER, RU),
                   bool(tail) and not no_never and not unk_no_never)
            expect("%s final phase-1 message starts 'cannot determine creation result, and never will'" % kind,
                   msg1.startswith("cannot determine creation result, and never will"))
            expect("%s 0 log lines 'create outcome escalated' / 'deletion waiting on create outcome'" % kind,
                   nesc == 0 and nwait == 0 if L else False)
            expect("%s gone within 60 s of the delete" % kind, gsec is not None and gsec <= 60)
            if mode == "unans" and kind == "Issue":
                # oasgen #1044: Issue declares no delete verb -> released with DeleteNotDeclared, never Kept
                expect("%s exactly 1 Warning event %s" % (kind, R_DND), ev[R_DND] == (1, 1))
                expect("%s 0 events %s" % (kind, R_KEPT), ev[R_KEPT] == (0, 0) if E else False)
            else:
                expect("%s exactly 1 Warning event %s" % (kind, R_KEPT), ev[R_KEPT] == (1, 1))
            expect("%s 0 events %s / %s" % (kind, R_UNRES, R_WAIT), ev[R_UNRES] == (0, 0) and ev[R_WAIT] == (0, 0) if E else False)
            if kind == "Milestone" and (any(R_UNRES in x or R_WAIT in x for x in after) or nesc or nwait):
                print("  FIX INCOMPLETE: the Milestone-unreadable arm still escalates on a version that should carry the fix")
        else:
            e1 = any(R_UNRES in x for x in s1); e2 = any(R_WAIT in x for x in s2)
            escalated["p1"] = e1; escalated["p2"] = e2
            expect("Label Ready reaches %s in phase 1" % R_UNRES, e1)
            expect("Label Ready reaches %s in phase 2" % R_WAIT, e2)
            expect("Label exactly 1 log line 'create outcome escalated' (final log)", nesc == 1)
            expect("Label exactly 1 log line 'deletion waiting on create outcome' (final log)", nwait == 1)
            bounds = [o.get("bound") for m in (M_ESC, M_WAIT) for o in (esc_lines(L, obj, m) if L else [])]
            expect("Label escalation lines carry bound %s" % BOUND, bool(bounds) and all(b == BOUND for b in bounds))
            expect("Label exactly 1 Warning event %s" % R_UNRES, ev[R_UNRES] == (1, 1))
            expect("Label exactly 1 Warning event %s" % R_WAIT, ev[R_WAIT] == (1, 1))
            fin = bool(last2) and "composition.krateo.io/finalizer" in (last2[-1].get("finalizers") or []) and not gone
            expect("Label still present after 300 s with its finalizer", fin)
    if pre_failed:
        print("\nPRECONDITION FAILED: every result above is UNINTERPRETABLE")
    if not (escalated.get("p1") and escalated.get("p2")):
        print("\nCONTROL FAILED: the discriminating observation on Issue/Milestone is uninterpretable")
    allpass = bool(all(res) and not pre_failed and escalated.get("p1") and escalated.get("p2"))
    print("\nOVERALL: %s" % ("ALL PASS" if allpass else "NOT ALL PASS (see FAIL / INSTRUMENT FAILED / CONTROL FAILED lines)"))
    print("RESULT: %d/%d expectations pass%s" % (sum(1 for x in res if x), len(res), "" if allpass else " (SOME FAILED, see above)"))
    return 0 if allpass else 1

if __name__ == "__main__":
    c, a = sys.argv[1], sys.argv[2:]
    sys.exit({"rec": cmd_rec, "logs": cmd_logs, "events": cmd_events, "ann": cmd_ann, "report": cmd_report}[c](a) or 0)

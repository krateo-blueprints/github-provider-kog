#!/usr/bin/env python3
"""Judge the crp layer from its captures. Standard library only; touches no cluster.

  python3 -I analyze.py <out-dir>

Reads <out-dir>/samples.tsv (one line per CR per 10 s: epoch, CR, generation, Ready status, Ready reason, Ready
lastTransitionTime, create-refused-since, external-create-succeeded; "-" = absent; a failed read is `epoch<TAB>CR<TAB>ERR`),
<out-dir>/schedule.tsv (epoch of the admin actions the harness took) and <out-dir>/fake.log (the fake's own request log).
Prints `  EXPECT <id>: <what> (<numbers>): PASS|FAIL`, `  INFO <id>: ...` and `  INSTRUMENT FAILED: ...` lines, then RESULT.
Exit 0 only if every EXPECT passes and nothing failed as an instrument.

The CRs: dk-refuse (DeployKey, every create 422 until switched), pr-refuse (PullRequest, every create 422; its findby listing is
taken down for a bounded interval), dk-ok (DeployKey, creates accepted from the start: the control).
"""
import datetime
import os
import sys

HOUR = 3600.0
# E1 tolerance: the stamp is written inside the refused create call itself (recordAndReportCreateRefusal), right after the
# vendor's answer, so the real gap is well under a second; the annotation has 1 s resolution (RFC3339, truncated), so it can read up
# to 1 s EARLIER than the fake's logged moment. The upper bound is one resync (180 s), the brief's "within one reconcile".
E1_LO, E1_HI = -1.5, 180.0
# E3/E4 arrival bound: the reason is set by a refused create, and a create attempt runs at least once per resync (180 s, with
# retries inside the cycle), so it must appear within a few resyncs after the hour is up. 900 s = five resyncs.
ARRIVE = 900.0
# E4: how long after the outage ended the Unknown reading may still be sampled.
OUTAGE_SLACK = 300.0

fails, ins, npass, nfail = [], [], [0], [0]


def ex(i, what, nums, ok):
    print("  EXPECT %s: %s (%s): %s" % (i, what, nums, "PASS" if ok else "FAIL"))
    npass[0] += 1 if ok else 0
    nfail[0] += 0 if ok else 1


def info(i, text):
    print("  INFO %s: %s" % (i, text))


def ifail(text):
    print("  INSTRUMENT FAILED: %s" % text)
    ins.append(text)


def iso(s):
    return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()


def load(out):
    samples, errs = {}, {}
    with open(os.path.join(out, "samples.tsv")) as f:
        for ln in f:
            p = ln.rstrip("\n").split("\t")
            if len(p) == 3 and p[2] == "ERR":
                errs[p[1]] = errs.get(p[1], 0) + 1
            elif len(p) == 8:
                try:
                    samples.setdefault(p[1], []).append(dict(t=float(p[0]), gen=p[2], st=p[3], rs=p[4], ltt=p[5], ann=p[6], ext=p[7]))
                except ValueError:
                    ifail("unparsable sample line %r" % ln[:120])
            elif ln.strip():
                ifail("unparsable sample line %r" % ln[:120])
    sched = {}
    with open(os.path.join(out, "schedule.tsv")) as f:
        for ln in f:
            p = ln.split()
            if len(p) == 2:
                sched[p[0]] = float(p[1])
    log = []
    with open(os.path.join(out, "fake.log")) as f:
        for ln in f:
            p = ln.rstrip("\n").split(" ", 4)
            if len(p) >= 4 and p[3].isdigit():
                log.append((iso(p[0]), p[1], p[2], int(p[3]), p[4] if len(p) > 4 else ""))
    return samples, errs, sched, log


def first(rows, pred):
    for r in rows:
        if pred(r):
            return r
    return None


def main():
    out = sys.argv[1]
    samples, errs, sched, log = load(out)
    names = ("dk-refuse", "pr-refuse", "dk-ok")
    for n in names:
        if len(samples.get(n, [])) < 100:
            ifail("%s: only %d samples (need >= 100)" % (n, len(samples.get(n, []))))
        if errs.get(n, 0) > 10:
            ifail("%s: %d failed reads (more than 10)" % (n, errs[n]))
        elif errs.get(n):
            info("reads", "%s: %d failed reads of %d (below the 10 that voids the run)" % (n, errs[n], len(samples.get(n, [])) + errs[n]))
    if not log:
        ifail("fake log empty")
    if ins:
        return finish()
    dk, pr, ok = samples["dk-refuse"], samples["pr-refuse"], samples["dk-ok"]

    def annval(rows):
        v = [r["ann"] for r in rows if r["ann"] != "-"]
        return v[0] if v else None

    def ann_epoch(a):
        try:
            return iso(a)
        except ValueError:
            ifail("annotation %r is not RFC3339" % a)
            return None

    def reasons(rows):
        seq = []
        for r in rows:
            k = "%s/%s" % (r["st"], r["rs"])
            if not seq or seq[-1][0] != k:
                seq.append((k, r["t"]))
        return seq

    def crp(rows):
        return first(rows, lambda r: r["rs"] == "CreateRefusedPersistently")

    t0 = min(r["t"] for r in dk + pr + ok)
    for n, rows in (("dk-refuse", dk), ("pr-refuse", pr), ("dk-ok", ok)):
        info("reasons", "%s Ready sequence (elapsed s): %s" % (n, "; ".join("%s @%ds" % (k, t - t0) for k, t in reasons(rows))))

    # ---- E1: the stamp appears, at the first refused POST
    a_dk = annval(dk)
    posts422 = [e for e in log if e[1] == "POST" and e[2].startswith("/repos/") and "/refuse-dk/keys" in e[2] and e[3] == 422]
    if not posts422:
        ifail("the fake logged no refused POST for refuse-dk")
    e_dk = ann_epoch(a_dk) if a_dk else None
    if a_dk is None:
        ex("E1", "krateo.io/create-refused-since appears on the refused DeployKey", "never appeared in %d samples" % len(dk), False)
    elif posts422 and e_dk is not None:
        d = e_dk - posts422[0][0]
        ex("E1", "the stamp is within one reconcile of the first refused POST (tolerance %.1f..%.0f s)" % (E1_LO, E1_HI),
           "stamp %s, first refused POST %s, delta %.1f s" % (a_dk, datetime.datetime.fromtimestamp(posts422[0][0], datetime.timezone.utc).strftime("%H:%M:%S.%f")[:-3], d),
           E1_LO <= d <= E1_HI)

    # ---- E2: never changes, never cleared, for the whole run (including after the vendor accepts)
    seen, bad = None, 0
    for r in dk:
        if r["ann"] == "-":
            if seen is not None:
                bad += 1
        elif seen is None:
            seen = r["ann"]
        elif r["ann"] != seen:
            bad += 1
    ex("E2", "the stamp never changes and is never cleared over the whole run", "%d samples, %d deviating" % (len(dk), bad), seen is not None and bad == 0)

    # ---- E3: the reason, measured from the annotation
    c = crp(dk)
    if e_dk is None:
        ex("E3a", "CreateRefusedPersistently is not reported before stamp + 3600 s", "no stamp", False)
        ex("E3b", "it is reported within %.0f s after that" % ARRIVE, "no stamp", False)
    else:
        early = first(dk, lambda r: r["rs"] == "CreateRefusedPersistently" and r["t"] < e_dk + HOUR)
        ex("E3a", "CreateRefusedPersistently is not reported before stamp + 3600 s", "first report %s" % ("none" if c is None else "%.0f s after the stamp" % (c["t"] - e_dk)), early is None)
        delta = None if c is None else c["t"] - e_dk
        ex("E3b", "it is reported within %.0f s after stamp + 3600 s" % ARRIVE, "delta from the stamp %s s" % ("none" if delta is None else "%.0f" % delta),
           delta is not None and HOUR <= delta <= HOUR + ARRIVE)
        if c is not None:
            n422 = len([e for e in posts422 if e[0] <= c["t"]])
            info("E3", "delta stamp -> first CreateRefusedPersistently sample = %.0f s; refused POSTs for refuse-dk before it = %d; Ready lastTransitionTime at that sample %s (stamp %s)" % (delta, n422, c["ltt"], a_dk))

    # ---- E4: an observe error mid-window; the stamp holds and the report is still anchored on it
    ob, oe = sched.get("outage_start"), sched.get("outage_end")
    a_pr = annval(pr)
    e_pr = ann_epoch(a_pr) if a_pr else None
    if ob is None or oe is None:
        ifail("E4: the outage was not scheduled/finished (schedule.tsv: %s)" % sorted(sched))
        ex("E4a", "an observe error happened mid-window", "outage not run", False)
    else:
        l500 = [e for e in log if e[1] == "GET" and "/refuse-pr/pulls" in e[2] and e[3] == 500 and ob <= e[0] <= oe + 2]
        unk = [r for r in pr if r["st"] == "Unknown" and ob <= r["t"] <= oe + OUTAGE_SLACK]
        info("E4", "outage %.0f..%.0f s (%.0f s long) after the stamp; listing 500s served: %d; Ready=Unknown samples in/after it: %d%s" % (
            ob - (e_pr or ob), oe - (e_pr or ob), oe - ob, len(l500), len(unk),
            "" if not unk else " (first %s %.0f s after the outage began, reason %s)" % ("sample", unk[0]["t"] - ob, unk[0]["rs"])))
        happened = len(l500) >= 1 and len(unk) >= 1
        if not happened:
            ifail("E4: the observe error did not happen (500s served=%d, Ready=Unknown samples=%d); the window proves nothing" % (len(l500), len(unk)))
        ex("E4a", "an observe error happened mid-window: the fake served listing 500s and Ready went Unknown", "500s=%d, Unknown samples=%d" % (len(l500), len(unk)), happened)
        vals = {r["ann"] for r in pr if r["ann"] != "-"}
        ex("E4b", "the PullRequest stamp is unchanged across the outage", "distinct values %s" % sorted(vals), len(vals) == 1 and not first(pr, lambda r: r["ann"] == "-" and e_pr is not None and r["t"] > e_pr + 30))
        cp = crp(pr)
        if e_pr is None:
            ex("E4c", "the report is anchored on the original stamp", "no stamp", False)
        else:
            d = None if cp is None else cp["t"] - e_pr
            lastu = [r for r in pr if r["st"] == "Unknown"]
            re_anchor = (lastu[-1]["t"] - e_pr + HOUR) if lastu else None
            ex("E4c", "the report arrives at stamp + 3600 s (+ up to %.0f s), not an hour after the Unknown" % ARRIVE,
               "delta from the stamp %s s; an hour after the last Unknown would be %s s" % ("none" if d is None else "%.0f" % d, "-" if re_anchor is None else "%.0f" % re_anchor),
               d is not None and HOUR <= d <= HOUR + ARRIVE and (re_anchor is None or d < re_anchor - 60))

    # ---- E5: clearing
    sw = sched.get("switch_accept")
    if sw is None:
        ifail("E5: the vendor was never switched to accept")
        ex("E5a", "Ready=True after the vendor accepts the create", "not switched", False)
    else:
        gen0 = [r["gen"] for r in dk if r["t"] <= sw]
        gen1 = [r["gen"] for r in dk if r["t"] > sw]
        rt = first([r for r in dk if r["t"] > sw], lambda r: r["st"] == "True")
        ex("E5a", "Ready=True within 900 s of the vendor accepting the create, reason CreateRefusedPersistently gone", "%s" % ("never" if rt is None else "after %.0f s" % (rt["t"] - sw)), rt is not None and rt["t"] - sw <= 900)
        ex("E5b", "no spec change was made (metadata.generation constant)", "generation before %s, after %s" % (sorted(set(gen0)), sorted(set(gen1))), len(set(gen0 + gen1)) == 1)
        last = dk[-1]
        info("E5", "after clearing: external-create-succeeded %s; create-refused-since %s (%s); last Ready %s/%s; refused POSTs after the switch: %d, created: %d" % (
            "written (%s)" % last["ext"] if last["ext"] != "-" else "NOT written", "remained" if last["ann"] == seen else "CHANGED/removed", last["ann"],
            last["st"], last["rs"], len([e for e in log if "/refuse-dk/keys" in e[2] and e[1] == "POST" and e[3] == 422 and e[0] > sw]),
            len([e for e in log if "/refuse-dk/keys" in e[2] and e[1] == "POST" and e[3] == 201])))
        if rt is not None and last["ext"] != "-" and seen:
            try:
                info("E5", "external-create-succeeded is %s the stamp (%.0f s)" % ("AFTER" if iso(last["ext"]) > iso(seen) else "not after", iso(last["ext"]) - iso(seen)))
            except ValueError:
                ifail("external-create-succeeded %r is not RFC3339" % last["ext"])

    # ---- C1: the control
    created = [e for e in log if e[1] == "POST" and "/ok-dk/keys" in e[2] and e[3] == 201]
    if not created:
        ifail("C1: the fake never created the control key (the control did not run)")
    anns = [r for r in ok if r["ann"] != "-"]
    crps = [r for r in ok if r["rs"] == "CreateRefusedPersistently"]
    ex("C1a", "the control DeployKey (creates accepted) never gets create-refused-since", "%d of %d samples carry it" % (len(anns), len(ok)), len(anns) == 0 and bool(created))
    ex("C1b", "the control never reports CreateRefusedPersistently, and did reach Ready=True", "%d reports; Ready=True samples %d of %d" % (len(crps), len([r for r in ok if r["st"] == "True"]), len(ok)),
       len(crps) == 0 and any(r["st"] == "True" for r in ok))
    return finish()


def finish():
    n, p = npass[0] + nfail[0], npass[0]
    if n > 0 and p == n and not ins:
        print("RESULT: %d/%d expectations pass" % (p, n))
        return 0
    print("RESULT: %d/%d expectations pass (SOME FAILED, see above; instrument failures=%d)" % (p, n, len(ins)))
    return 1


if __name__ == "__main__":
    sys.exit(main())

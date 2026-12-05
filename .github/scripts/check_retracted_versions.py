#!/usr/bin/env python3
# Vendored from krateo-blueprints/krateo-gcp-blueprint@.github/scripts/check_retracted_versions.py blob 99889d495cae269a66d26ea2b2f1f49bad13bc36;
# docstring adapted to this repo (run-by line, chart-directory example), code unchanged. Change it upstream and re-vendor.
# It resolves the repo root as two directories above itself, so it must stay at .github/scripts/.
"""Validate retracted-versions.yaml, the shape installer's retraction gate reads.

Run by .github/workflows/lint.yaml, job config-chart-matches (this file: .github/scripts/check_retracted_versions.py):
  check_retracted_versions.py --self-test   each rule must reject its bad entry with its EXACT message
  check_retracted_versions.py               the real file at the repo root

Published charts are discovered the way release-oci.yaml does: every Chart.yaml under the repo that is
not under an examples/fixtures/test/docs-style directory and is not a vendored subchart (parent dir named
`charts` whose grandparent is itself a chart). The chart's NAME is the `name:` in its Chart.yaml, not its
directory name (in this repo `chart/` publishes `github-provider-kog` and `config-chart/` publishes `github-provider-kog-config`: neither matches).
"""
import os
import sys

import yaml

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ENTRY_KEYS = {"version", "versions", "charts", "use", "reason"}
# release-oci's own prune list: a Chart.yaml under any of these is never published.
PRUNE = {".git", "node_modules", "examples", "example", "__fixtures__", "fixtures", "testdata",
         "test", "tests", "e2e", "sample", "samples", "docs"}


def published_charts(root):
    """Return (set of chart names, list of problems reading Chart.yaml files)."""
    names, problems = set(), []
    for d, dirs, files in os.walk(root):
        dirs[:] = sorted(x for x in dirs if x not in PRUNE)
        if "Chart.yaml" not in files or d == root:
            continue
        parent = os.path.dirname(d)
        if os.path.basename(parent) == "charts" and os.path.isfile(
            os.path.join(os.path.dirname(parent), "Chart.yaml")
        ):
            continue
        path = os.path.relpath(os.path.join(d, "Chart.yaml"), root)
        try:
            with open(os.path.join(d, "Chart.yaml")) as f:
                name = (yaml.safe_load(f) or {}).get("name")
        except (yaml.YAMLError, AttributeError) as e:
            problems.append("%s: cannot read the chart name: %s" % (path, e))
            continue
        if not isinstance(name, str) or not name.strip():
            problems.append("%s: no name" % path)
            continue
        names.add(name)
    return names, problems


def desc(v):
    return "%r (%s)" % (v, type(v).__name__)


def nonempty_str(v):
    return isinstance(v, str) and bool(v.strip())


def validate(raw, published):
    """One message per violation. Never raises on a document that parsed."""
    try:
        doc = yaml.safe_load(raw)
    except yaml.YAMLError as e:
        return ["unparseable: %s" % e]
    if not isinstance(doc, dict) or "retracted" not in doc or doc["retracted"] is None:
        return ["the retracted key is absent or null; an empty list must be written as `retracted: []`"]
    if set(doc) != {"retracted"}:
        return ["unknown top-level keys: %s" % sorted(set(doc) - {"retracted"}, key=str)]
    if not isinstance(doc["retracted"], list):
        return ["unparseable: retracted must be a list"]
    errs = []
    seen = {}  # (version, chart) -> index of the entry that first listed it
    for i, e in enumerate(doc["retracted"]):
        p = "entry %d: " % i
        if not isinstance(e, dict):
            errs.append(p + "not a mapping")
            continue
        extra = set(e) - ENTRY_KEYS
        if extra:
            errs.append(p + "unknown keys %s" % sorted(extra, key=str))

        # --- which versions: exactly one of version / versions ---
        versions = []
        has_v, has_vs = "version" in e, "versions" in e
        if has_v and has_vs:
            errs.append(p + "both version and versions are set; give exactly one")
        elif not has_v and not has_vs:
            errs.append(p + "neither version nor versions is set; give exactly one")
        if has_v:
            if not isinstance(e["version"], str):
                errs.append(p + "version is not a string: %s" % desc(e["version"]))
            elif not e["version"].strip():
                errs.append(p + "version is empty")
            else:
                versions.append(e["version"])
        if has_vs:
            vs = e["versions"]
            if not isinstance(vs, list):
                errs.append(p + "versions is not a list: %s" % desc(vs))
            elif not vs:
                errs.append(p + "versions is an empty list; give a non-empty list or use version")
            else:
                local = set()
                for j, v in enumerate(vs):
                    if not nonempty_str(v):
                        errs.append(p + "versions[%d] is not a non-empty string: %s" % (j, desc(v)))
                        continue
                    if v in local:
                        errs.append(p + "versions lists %s more than once" % v)
                        continue
                    local.add(v)
                    versions.append(v)

        # --- which charts ---
        charts = e.get("charts")
        names = []
        if not isinstance(charts, list) or not charts:
            errs.append(p + "names no chart")
        else:
            for k, c in enumerate(charts):
                if not nonempty_str(c):
                    errs.append(p + "charts[%d] is not a non-empty string: %s" % (k, desc(c)))
                elif c in names:
                    errs.append(p + "charts lists %s more than once" % c)
                elif c not in published:
                    errs.append(p + "chart %r is not published by this repo" % c)
                    names.append(c)
                else:
                    names.append(c)

        # --- use ---
        use = e.get("use")
        if "use" not in e or use is None or (isinstance(use, str) and not use.strip()):
            errs.append(p + "no use")
        elif not isinstance(use, str):
            errs.append(p + "use is not a string: %s" % desc(use))
        elif use in versions:
            errs.append(p + "use %s is itself one of the retracted versions in this entry" % use)
        reason = e.get("reason")
        if reason is None or (isinstance(reason, str) and not reason.strip()):
            errs.append(p + "no reason")
        elif not isinstance(reason, str):
            errs.append(p + "reason is not a string: %s" % desc(reason))

        # --- duplicates across entries: the same version of the same chart, listed twice ---
        for v in versions:
            for c in names:
                if (v, c) in seen and seen[(v, c)] != i:
                    errs.append(p + "%s of %s is already retracted by entry %d" % (v, c, seen[(v, c)]))
                else:
                    seen.setdefault((v, c), i)
    return errs


GOOD = """retracted:
  - version: 0.1.0
    charts: [chart-a]
    use: 0.1.1
    reason: measured
"""


def self_test():
    pub = {"chart-a", "chart-b"}

    # ARM 1, and it gates the rest: a validator that rejects the valid entry or the empty list
    # "detects" every defect below, so none of them would prove anything.
    for name, text in (("empty list", "retracted: []\n"), ("valid entry", GOOD)):
        errs = validate(text, pub)
        print("%s: %s" % ("ok  " if not errs else "FAIL", name))
        if errs:
            print("ARM 1 FAILED: the validator rejects %s: %s" % (name, errs))
            print("every rejection case below would pass vacuously, so none was run")
            return 1

    E = "entry 0: "
    def entry(**kw):
        lines = ["retracted:", "  - " + ("%s" % kw.pop("_first", "version: 0.1.0"))]
        base = {"charts": "[chart-a]", "use": "0.1.1", "reason": "measured"}
        base.update(kw)
        for k, v in base.items():
            if v is not None:
                lines.append("    %s: %s" % (k, v))
        return "\n".join(lines) + "\n"

    cases = [
        ("good versions list", entry(_first="versions: [0.1.0, 0.1.2]"), []),
        ("good two charts", entry(charts="[chart-a, chart-b]"), []),
        ("key absent", "# nothing\n", ["the retracted key is absent or null; an empty list must be written as `retracted: []`"]),
        ("key null", "retracted:\n", ["the retracted key is absent or null; an empty list must be written as `retracted: []`"]),
        ("not a list", "retracted: {}\n", ["unparseable: retracted must be a list"]),
        ("unknown top-level key", "retracted: []\nextra: 1\n", ["unknown top-level keys: ['extra']"]),
        ("entry not a mapping", "retracted: [x]\n", [E + "not a mapping"]),
        # defect 6: separate messages
        ("version and versions", entry(versions="[0.1.2]"), [E + "both version and versions are set; give exactly one"]),
        ("neither", entry(_first="charts: [chart-a]", charts=None), [E + "neither version nor versions is set; give exactly one"]),
        ("empty versions", entry(_first="versions: []"), [E + "versions is an empty list; give a non-empty list or use version"]),
        ("empty version string", entry(_first="version: ''"), [E + "version is empty"]),
        # defect 5: float version names the value
        ("version is a float", entry(_first="version: 0.1"), [E + "version is not a string: 0.1 (float)"]),
        ("version is an int", entry(_first="version: 1"), [E + "version is not a string: 1 (int)"]),
        # defect 2: element validation
        ("versions elements", entry(_first="versions: [null, 5, '', [1]]"), [
            E + "versions[0] is not a non-empty string: None (NoneType)",
            E + "versions[1] is not a non-empty string: 5 (int)",
            E + "versions[2] is not a non-empty string: '' (str)",
            E + "versions[3] is not a non-empty string: [1] (list)"]),
        ("versions not a list", entry(_first="versions: 0.1.0"), [E + "versions is not a list: '0.1.0' (str)"]),
        # defect 1: use equals the retracted version
        ("use equals version", entry(use="0.1.0"), [E + "use 0.1.0 is itself one of the retracted versions in this entry"]),
        ("use in versions", entry(_first="versions: [0.1.0, 0.1.1]"), [E + "use 0.1.1 is itself one of the retracted versions in this entry"]),
        # defect 3: duplicates
        ("duplicate in versions", entry(_first="versions: [0.1.0, 0.1.0]"), [E + "versions lists 0.1.0 more than once"]),
        ("duplicate across entries", GOOD + GOOD.split("\n", 1)[1],
            ["entry 1: 0.1.0 of chart-a is already retracted by entry 0"]),
        ("same version, other chart is legal", GOOD + GOOD.split("\n", 1)[1].replace("chart-a", "chart-b"), []),
        ("duplicate chart", entry(charts="[chart-a, chart-a]"), [E + "charts lists chart-a more than once"]),
        # defect 4: unhashable chart entry must not traceback
        ("charts nested list", entry(charts="[[chart-a]]"), [E + "charts[0] is not a non-empty string: ['chart-a'] (list)"]),
        ("charts mapping element", entry(charts="[{a: 1}]"), [E + "charts[0] is not a non-empty string: {'a': 1} (dict)"]),
        ("unknown chart", entry(charts="[chart-a, frontend]"), [E + "chart 'frontend' is not published by this repo"]),
        ("no charts", entry(charts="[]"), [E + "names no chart"]),
        ("missing use", entry(use=None), [E + "no use"]),
        ("use is a float", entry(use="1.1"), [E + "use is not a string: 1.1 (float)"]),
        ("missing reason", entry(reason=None), [E + "no reason"]),
        ("unknown key", entry(extra="x"), [E + "unknown keys ['extra']"]),
        ("mixed-type unknown keys", entry(**{"1": "x", "extra": "y"}), [E + "unknown keys [1, 'extra']"]),
        ("reason is a list", entry(reason="[a]"), [E + "reason is not a string: ['a'] (list)"]),
    ]
    bad = 0
    for name, text, want in cases:
        try:
            errs = validate(text, pub)
        except Exception as ex:  # a traceback is itself a defect
            errs = ["RAISED %s: %s" % (type(ex).__name__, ex)]
        ok = errs == want
        print("%s: %s" % ("ok  " if ok else "FAIL", name))
        if not ok:
            print("      want %s\n      got  %s" % (want, errs))
        bad += not ok

    # discovery: name from Chart.yaml (not the dir), vendored subchart and pruned dirs excluded
    import tempfile
    with tempfile.TemporaryDirectory() as t:
        def mk(rel, name):
            os.makedirs(os.path.join(t, rel))
            with open(os.path.join(t, rel, "Chart.yaml"), "w") as f:
                f.write("name: %s\n" % name)
        mk("blueprints/s/r/chart", "first-class")
        mk("blueprints/s/r/chart/charts/dep", "vendored")
        mk("blueprints/s/r/chart/examples/x", "example-only")
        mk("operator/op", "operator-chart")
        mk("loose/charts/not-a-dep", "charts-dir-without-parent-chart")
        names, problems = published_charts(t)
        want = {"first-class", "operator-chart", "charts-dir-without-parent-chart"}
        ok = names == want and not problems
        print("%s: discovery (name from Chart.yaml; vendored and pruned excluded)" % ("ok  " if ok else "FAIL"))
        if not ok:
            print("      want %s\n      got  %s %s" % (sorted(want), sorted(names), problems))
        bad += not ok
    return bad


def main():
    if "--self-test" in sys.argv:
        return 1 if self_test() else 0
    pub, problems = published_charts(ROOT)
    if not pub:
        print("no Chart.yaml found")
        return 1
    with open(os.path.join(ROOT, "retracted-versions.yaml")) as f:
        errs = problems + validate(f.read(), pub)
    for m in errs:
        print("retracted-versions.yaml: " + m)
    print("published charts: %d" % len(pub))
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main())

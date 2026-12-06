#!/usr/bin/env python3
"""Every admission-time rule written in an asset must be in the CRD oasgen generates from it.

An asset can carry `x-kubernetes-validations` (CEL). oasgen-provider >= 1.8.4 copies them into the
generated CRD; older oasgen drops them silently, and it also drops a rule the apiserver would refuse
to compile, reporting that only as a render warning (oasgen-provider#1121). So a rule can be written,
reviewed and merged and still never reach a cluster. This check reads the RENDERED CRD, not the
warnings:

  - collect every x-kubernetes-validations entry in chart/assets/*.yaml, with its location;
  - for each, find the exact rule and message in the CRD of the kind whose RestDefinition reads that
    asset, and print where (MISSING otherwise);
  - fail if the render errors mention x-kubernetes-validations at all;
  - fail a VACUOUS rule: a field the rule tests with has(self.X) that is in the `required` list of the
    object the rule lands on is always present, so `has(self.title) || has(self.issue)` could never refuse.
    A CRD `default` does the same: the apiserver defaults BEFORE validating, so a field that carries a
    `default` (or whose object's `default` names it) is always present too, and the defaulted value
    would also re-enter the request body. Both are refused.

Presence in the CRD does not prove a rule works, so hack/cel-rule-examples.yaml also holds, per rule, CRs
that must be refused (with a message substring) and CRs that must be admitted. An example may name
`must_not_have: <dotted path>`: with --admit the dry-run response (-o json) must not contain that
path, which is how defaulting (a field the CR never set appearing in the stored object) is observed. Offline, --validate-examples
checks every example against the rendered CRD's structural schema (a CR that fails structurally is refused
before CEL runs, which would make a refusal meaningless). In CI, --admit applies the rendered CRDs of the
kinds in that file to a cluster and runs each example with `kubectl create --dry-run=server`.

The rendered JSON comes from hack/render_crds.py.

Usage: assert-cel-rules.py <repo root> <rendered.json>
       assert-cel-rules.py --validate-examples <repo root> <rendered.json>
       assert-cel-rules.py --admit --context kind-<name> <repo root> <rendered.json>
                                                                   (needs kubectl and a kind cluster)
       assert-cel-rules.py --self-test

Exit status: 0 ok, 1 a rule is missing/vacuous or an example is wrongly admitted/refused,
2 the instrument failed (a control CR was refused, kubectl broke, an example is not structurally valid,
or --admit was not given a --context starting with `kind-`).

--admit APPLIES the rendered CRDs (a real write). It therefore refuses, before any kubectl call, unless
--context names a kind cluster, passes that context on every kubectl call, and never uses the current one.
"""
import copy
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

import yaml

KEY = "x-kubernetes-validations"


def authored(doc):
    """[(location, rule, message)] for every validation entry in an OAS document."""
    found = []

    def walk(node, path):
        if isinstance(node, dict):
            for k, v in node.items():
                here = path + [k]
                if k == KEY and isinstance(v, list):
                    for i, entry in enumerate(v):
                        found.append(("/" + "/".join(here + [str(i)]), entry.get("rule"), entry.get("message")))
                else:
                    walk(v, here)
        elif isinstance(node, list):
            for i, v in enumerate(node):
                walk(v, path + [str(i)])

    walk(doc, [])
    return found


def expected_crd_path(location):
    """Where oasgen puts a rule written under a request body schema: the body root is `spec`,
    `properties/x` is `.x`, `items` is `[]`. None when the location is not under a request body."""
    parts = location.strip("/").split("/")
    if "requestBody" not in parts or "schema" not in parts:
        return None
    rest = parts[parts.index("schema") + 1:-2]  # drop `x-kubernetes-validations` and the index
    path = "spec"
    i = 0
    while i < len(rest):
        if rest[i] == "properties" and i + 1 < len(rest):
            path += "." + rest[i + 1]
            i += 2
        elif rest[i] == "items":
            path += "[]"
            i += 1
        else:
            return None
    return path


def crd_rules(crd):
    """{(rule, message): [(crd path, required list of that object, defaulted fields), ...]} for every validation
    entry in a CRD's schemas. A defaulted field is one of the object's properties that carries a `default`, or a
    key of the object's own `default` value."""
    found = {}

    def walk(node, path):
        if isinstance(node, dict):
            for k, v in node.items():
                if k == KEY and isinstance(v, list):
                    for entry in v:
                        defaulted = {n for n, sub in (node.get("properties") or {}).items()
                                     if isinstance(sub, dict) and "default" in sub}
                        if isinstance(node.get("default"), dict):
                            defaulted |= set(node["default"])
                        found.setdefault((entry.get("rule"), entry.get("message")), []).append(
                            (path, node.get("required") or [], sorted(defaulted)))
                elif k == "properties" and isinstance(v, dict):
                    for name, sub in v.items():
                        walk(sub, path + "." + name)
                elif k == "items":
                    walk(v, path + "[]")
                else:
                    walk(v, path)
        elif isinstance(node, list):
            for v in node:
                walk(v, path)

    for version in crd["spec"].get("versions", []):
        schema = (version.get("schema") or {}).get("openAPIV3Schema") or {}
        walk(schema, "")
    return {k: [(p.lstrip("."), req, dfl) for p, req, dfl in v] for k, v in found.items()}


def check(assets, rendered):
    """assets: {file name: OAS document}; rendered: oasgen-render JSON plus the `assets` map.
    Returns (rows, problems); a row is (asset, location, rule, found-at or 'MISSING')."""
    owner = {}  # asset file name -> CRD
    by_rd = {}
    for crd in rendered.get("crds") or []:
        by_rd[(crd["metadata"].get("annotations") or {}).get("krateo.io/owned-by-restdefinition")] = crd
    for rd, files in (rendered.get("assets") or {}).items():
        for f in files:
            if rd in by_rd:
                owner[f] = by_rd[rd]
    rows, problems = [], []
    for name in sorted(assets):
        for location, rule, message in authored(assets[name]):
            crd = owner.get(name)
            if crd is None:
                rows.append((name, location, rule, "MISSING"))
                problems.append("%s: no generated CRD for this asset, so %s cannot be found" % (name, location))
                continue
            hits = crd_rules(crd).get((rule, message), [])
            want = expected_crd_path(location)
            if want is not None:
                hits = [h for h in hits if h[0] == want]
            if hits:
                paths = [h[0] for h in hits]
                rows.append((name, location, rule, "%s %s" % (crd["spec"]["names"]["kind"], ", ".join(paths))))
                for path, required, defaulted in hits:
                    used = sorted(set(re.findall(r"has\(self\.([A-Za-z0-9_]+)\)", rule)))
                    print("  required at %s %s: %s; defaulted: %s; rule tests has(): %s"
                          % (crd["spec"]["names"]["kind"], path, required, defaulted, used))
                    for field in used:
                        if field in defaulted:
                            problems.append("%s %s: VACUOUS, has(self.%s) is always true because %s carries a default in the CRD at %s"
                                            % (name, location, field, field, path))
                        if field in required:
                            problems.append("%s %s: VACUOUS, has(self.%s) is always true because %s is in the required list at %s"
                                            % (name, location, field, field, path))
            else:
                rows.append((name, location, rule, "MISSING"))
                problems.append("%s %s: rule and message are not in the generated CRD%s"
                                % (name, location, " at %s" % want if want else ""))
    for e in rendered.get("errors") or []:
        if KEY in str(e.get("message", "")) or KEY in str(e.get("field", "")):
            problems.append("render error mentions %s: %s %s" % (KEY, e.get("restDefinition"), e.get("message")))
    return rows, problems


# Controls for the default scan. The chart no longer carries a default that could serve as a positive
# control, so the scan is proven not blind on an in-memory copy of a rendered CRD with a synthetic
# default injected (must-detect arm), and BranchProtection spec.enforce_admins is asserted to have NO
# default (regression check: the default was dropped, see docs/log.md 2026-12-06).
MUST_DETECT_PATH = "spec.__synthetic_default_control__"
NO_DEFAULT = ("BranchProtection", "spec.enforce_admins")


def defaults_in(crd):
    """[(path, value)] for every `default` in a CRD's schema."""
    found = []

    def walk(node, path):
        if isinstance(node, dict):
            if "default" in node:
                found.append((path.lstrip("."), node["default"]))
            for k, v in (node.get("properties") or {}).items():
                walk(v, path + "." + k)
            if isinstance(node.get("items"), dict):
                walk(node["items"], path + "[]")

    for version in crd["spec"].get("versions", []):
        walk((version.get("schema") or {}).get("openAPIV3Schema") or {}, "")
    return found


def report_defaults(rendered):
    """Print the CRD defaults of the kinds that carry a rule's kind; return problems for a blind scan."""
    seen = {}
    for kind, crd in crds_by_kind(rendered).items():
        for path, value in defaults_in(crd):
            seen.setdefault(kind, []).append((path, value))
    for kind in ("BranchProtection", "Environment", "PullRequest"):
        print("defaults in the rendered %s CRD: %s" % (kind, seen.get(kind) or "none"))
    problems = []
    crds = crds_by_kind(rendered)
    kind, path = NO_DEFAULT
    if kind not in crds:
        problems.append("default scan control failed: no rendered %s CRD, so the regression check cannot run" % kind)
    else:
        # must-detect arm: the same scan, on a deep copy with a synthetic default injected
        probe = copy.deepcopy(crds[kind])
        for version in probe["spec"].get("versions", []):
            spec = ((version.get("schema") or {}).get("openAPIV3Schema") or {}).get("properties", {}).get("spec")
            if isinstance(spec, dict):
                spec.setdefault("properties", {})[MUST_DETECT_PATH.split(".", 1)[1]] = {"type": "boolean", "default": False}
        if not any(p == MUST_DETECT_PATH for p, _ in defaults_in(probe)):
            problems.append("default scan control failed: an injected default at %s %s was not reported, so the scan is broken"
                            % (kind, MUST_DETECT_PATH))
        else:
            print("default scan must-detect control ok: injected default at %s %s was reported" % (kind, MUST_DETECT_PATH))
        if any(p == path for p, _ in seen.get(kind, [])):
            problems.append("%s %s carries a default again; it was dropped on purpose (oasgen-provider 1.8.6 runs the "
                            "requestTransform on an empty body)" % (kind, path))
        else:
            print("default scan regression check ok: %s %s has no default" % (kind, path))
    return problems


def report(rows, problems):
    print("%-22s %-70s %s" % ("asset", "location", "found at"))
    for name, location, rule, where in rows:
        print("%-22s %-70s %s" % (name, location, where))
        print("%-22s   rule: %s" % ("", rule))
    for p in problems:
        print("FAIL: " + p)
    if not rows:
        print("no x-kubernetes-validations in any asset")
    return 1 if problems else 0


def _schema(crd):
    return crd["spec"]["versions"][0]["schema"]["openAPIV3Schema"]


def structural_errors(value, schema, path):
    """What the apiserver's structural schema would refuse before CEL runs: wrong type, a missing
    required field, an enum miss, an unknown field. Only the keywords oasgen emits are handled."""
    if schema.get("x-kubernetes-preserve-unknown-fields") and "type" not in schema:
        return []
    kind = schema.get("type")
    errs = []
    if kind == "object":
        if not isinstance(value, dict):
            return ["%s: not an object" % path]
        for name in schema.get("required") or []:
            if name not in value:
                errs.append("%s: required field %s is missing" % (path, name))
        props = schema.get("properties") or {}
        for name, v in value.items():
            if name in props:
                errs += structural_errors(v, props[name], path + "." + name)
            elif not schema.get("x-kubernetes-preserve-unknown-fields") and "additionalProperties" not in schema:
                errs.append("%s: unknown field %s" % (path, name))
    elif kind == "array":
        if not isinstance(value, list):
            return ["%s: not an array" % path]
        for i, v in enumerate(value):
            errs += structural_errors(v, schema.get("items") or {}, "%s[%d]" % (path, i))
    elif kind == "string" and not isinstance(value, str):
        errs.append("%s: not a string" % path)
    elif kind == "integer" and (isinstance(value, bool) or not isinstance(value, int)):
        errs.append("%s: not an integer" % path)
    elif kind == "boolean" and not isinstance(value, bool):
        errs.append("%s: not a boolean" % path)
    if schema.get("enum") and value not in schema["enum"]:
        errs.append("%s: %r is not one of %s" % (path, value, schema["enum"]))
    return errs


def crds_by_kind(rendered):
    return {c["spec"]["names"]["kind"]: c for c in rendered.get("crds") or []}


def example_crs(examples, rendered):
    """[(kind, label, expect, message, CR, is_control)] for every example, controls first."""
    crds = crds_by_kind(rendered)
    out = []
    for kind, group in examples.items():
        crd = crds.get(kind)
        if crd is None:
            raise SystemExit("exit 2: examples name kind %s, which the render did not generate" % kind)
        version = crd["spec"]["versions"][0]["name"]
        api = "%s/%s" % (crd["spec"]["group"], version)

        def cr(spec, name):
            return {"apiVersion": api, "kind": kind, "metadata": {"name": name, "namespace": "default"}, "spec": spec}

        out.append((kind, "control", "admitted", None, cr(group["control"], "control"), True))
        for i, ex in enumerate(group["examples"]):
            out.append((kind, ex["name"], ex["expect"], ex.get("message"), cr(ex["spec"], "example-%d" % i), False))
    return sorted(out, key=lambda t: not t[5])


def validate_examples(examples, rendered):
    """Exit 2 when an example would be refused structurally; that proves nothing about the rule."""
    bad = 0
    for kind, label, expect, message, cr, _ in example_crs(examples, rendered):
        errs = structural_errors(cr["spec"], _schema(crds_by_kind(rendered)[kind])["properties"]["spec"], "spec")
        if expect == "refused" and not message:
            errs.append("a refused example needs a message substring")
        print("%-12s %-62s %s" % (kind, label, "structurally valid" if not errs else "; ".join(errs)))
        bad += bool(errs)
    return 2 if bad else 0


def path_absent(obj, dotted):
    """('instrument', parent) when the parent of the dotted path is not a dict in obj (a misspelt path or a
    response without the parent would otherwise pass vacuously); ('present', parent) when the last key is in
    the parent, a JSON null included; ('absent', parent) otherwise."""
    *head, last = dotted.split(".")
    parent = ".".join(head)
    node = obj
    for part in head:
        node = node.get(part) if isinstance(node, dict) else None
    if not isinstance(node, dict):
        return "instrument", parent
    return ("present" if last in node else "absent"), parent


def admit(examples, rendered, context):
    """Apply the rendered CRDs of the example kinds and run every example server-side, dry-run."""
    if not context or not context.startswith("kind-"):
        print("exit 2: --admit applies CRDs for real and needs --context kind-<name>, got %r; "
              "nothing was run" % (context,))
        return 2
    kubectl = ["kubectl", "--context", context]
    crds = crds_by_kind(rendered)
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "crds.yaml")
        with open(path, "w") as f:
            yaml.safe_dump_all([crds[k] for k in examples], f)
        for cmd in (kubectl + ["apply", "-f", path],
                    kubectl + ["wait", "--for=condition=Established", "--timeout=60s", "crd"]
                    + ["%s.%s" % (crds[k]["spec"]["names"]["plural"], crds[k]["spec"]["group"]) for k in examples]):
            done = subprocess.run(cmd, capture_output=True, text=True)
            print("$ " + " ".join(cmd[:5]) + "\n" + (done.stdout + done.stderr).strip())
            if done.returncode:
                return 2
    status = 0
    ex_must_not_have = {(k, ex["name"]): ex["must_not_have"] for k, g in examples.items()
                        for ex in g["examples"] if ex.get("must_not_have")}
    for kind, label, expect, message, cr, control in example_crs(examples, rendered):
        absent = ex_must_not_have.get((kind, label))
        done = subprocess.run(kubectl + ["create", "--dry-run=server", "-f", "-", "-o", "json" if absent else "name"],
                              input=yaml.safe_dump(cr), capture_output=True, text=True)
        said = (done.stdout + done.stderr).strip()
        admitted = done.returncode == 0
        print("[%s] %s: %s\n    kubectl: %s" % (kind, label, "admitted" if admitted else "refused", said))
        if control and not admitted:
            print("INSTRUMENT FAILURE: the control CR of %s was refused" % kind)
            return 2
        if admitted != (expect == "admitted"):
            print("FAIL: expected %s" % expect)
            status = status or 1
        elif admitted and absent:
            verdict, parent = path_absent(json.loads(done.stdout), absent)
            if verdict == "instrument":
                print("INSTRUMENT: parent %s not in the admitted object" % parent)
                return 2
            if verdict == "present":
                print("FAIL: the admitted object has %s (defaulting added a field the CR never set)" % absent)
                status = status or 1
            else:
                print("    ok: %s is absent from the admitted object (parent %s present)" % (absent, parent))
        elif not admitted and message not in said:
            print("FAIL: refused, but the error does not contain %r" % message)
            status = status or 1
    return status


def self_test():
    asset = {"paths": {"/x": {"post": {"requestBody": {"content": {"application/json": {"schema": {
        "type": "object",
        "properties": {"a": {"type": "string"}},
        KEY: [{"rule": "has(self.a)", "message": "a is needed"}],
    }}}}}}}}
    crd = lambda validations: {  # noqa: E731
        "metadata": {"annotations": {"krateo.io/owned-by-restdefinition": "ns/rd"}},
        "spec": {"names": {"kind": "Thing"}, "versions": [{"schema": {"openAPIV3Schema": {"properties": {
            "spec": {"type": "object", "properties": {"a": {"type": "string"}}, **validations}}}}}]},
    }
    good = {"crds": [crd({KEY: [{"rule": "has(self.a)", "message": "a is needed"}]})], "assets": {"ns/rd": ["x.yaml"]}}
    bad = {"crds": [crd({})], "assets": {"ns/rd": ["x.yaml"]}}
    wrong_place = {"crds": [crd({"properties": {"a": {KEY: [{"rule": "has(self.a)", "message": "a is needed"}]}}})],
                   "assets": {"ns/rd": ["x.yaml"]}}
    warned = dict(good, errors=[{"restDefinition": "ns/rd", "message": "dropped x-kubernetes-validations rule"}])
    failures = []
    for label, rendered, want_problems in (("positive: rule present", good, False),
                                           ("negative: rule absent", bad, True),
                                           ("negative: rule at the wrong path", wrong_place, True),
                                           ("negative: render error names the key", warned, True)):
        rows, problems = check({"x.yaml": asset}, rendered)
        ok = bool(problems) == want_problems
        print("self-test %-40s %s" % (label, "ok" if ok else "WRONG"))
        if not ok:
            failures.append(label)
    # a rule on a field the CRD already requires can never refuse anything
    vacuous = {"crds": [crd({KEY: [{"rule": "has(self.a)", "message": "a is needed"}], "required": ["a"]})],
               "assets": {"ns/rd": ["x.yaml"]}}
    rows, problems = check({"x.yaml": asset}, vacuous)
    ok = any("VACUOUS" in p for p in problems)
    print("self-test %-40s %s" % ("negative: rule on a required field", "ok" if ok else "WRONG"))
    if not ok:
        failures.append("vacuous")
    # a field with a CRD default is always present once the apiserver has defaulted it
    for label, extra in (("negative: rule on a defaulted field", {"properties": {"a": {"type": "string", "default": "x"}}}),
                         ("negative: object default names the field", {"default": {"a": "x"}})):
        body = {KEY: [{"rule": "has(self.a)", "message": "a is needed"}]}
        spec = crd(body)
        node = spec["spec"]["versions"][0]["schema"]["openAPIV3Schema"]["properties"]["spec"]
        node.update(extra)
        rows, problems = check({"x.yaml": asset}, {"crds": [spec], "assets": {"ns/rd": ["x.yaml"]}})
        ok = any("default" in p for p in problems)
        print("self-test %-40s %s" % (label, "ok" if ok else "WRONG"))
        if not ok:
            failures.append(label)
    # must_not_have: a misspelt path or a missing parent is an instrument failure, not a pass
    doc = {"spec": {"rsc": {"strict": True, "nul": None}}}
    for label, path, want in (("parent missing", "spec.rs.contexts", "instrument"),
                              ("parent misspelt", "spec.rsc2.contexts", "instrument"),
                              ("key present", "spec.rsc.strict", "present"),
                              ("key present as null", "spec.rsc.nul", "present"),
                              ("key absent, parent present", "spec.rsc.contexts", "absent")):
        got = path_absent(doc, path)[0]
        print("self-test %-40s %s" % ("must_not_have: " + label, "ok" if got == want else "WRONG"))
        if got != want:
            failures.append(label)
    # --admit applies CRDs for real: without a kind- context it must stop before any kubectl call
    calls = []
    real_run = subprocess.run
    subprocess.run = lambda *a, **k: calls.append(a) or real_run(["false"])
    try:
        quiet = os.devnull
        for label, context in (("no --context", None), ("--context gke_x", "gke_x")):
            calls.clear()
            with open(quiet, "w") as sink:
                saved, sys.stdout = sys.stdout, sink
                try:
                    code = admit({}, {}, context)
                finally:
                    sys.stdout = saved
            ok = code == 2 and not calls
            print("self-test %-40s %s" % ("admit refuses: " + label, "ok" if ok else "WRONG"))
            if not ok:
                failures.append(label)
    finally:
        subprocess.run = real_run
    # structural validation catches a CR the apiserver would refuse before CEL runs
    schema = {"type": "object", "required": ["a"], "properties": {"a": {"type": "string"}}}
    ok = not structural_errors({"a": "x"}, schema, "spec") and len(structural_errors({}, schema, "spec")) == 1
    print("self-test %-40s %s" % ("structural validator", "ok" if ok else "WRONG"))
    if not ok:
        failures.append("structural")
    return 1 if failures else 0


def main(argv):
    if argv[1:] == ["--self-test"]:
        return self_test()
    mode = None
    context = None
    if "--context" in argv:
        i = argv.index("--context")
        context, argv = (argv[i + 1] if i + 1 < len(argv) else None), argv[:i] + argv[i + 2:]
    if argv[1:2] and argv[1] in ("--validate-examples", "--admit"):
        mode, argv = argv[1], argv[:1] + argv[2:]
    if mode == "--admit" and not (context or "").startswith("kind-"):
        return admit({}, {}, context)  # refuses before anything is read or run
    root = argv[1] if len(argv) > 1 else "."
    rendered = json.load(open(argv[2] if len(argv) > 2 else "rendered.json"))
    if mode:
        with open(os.path.join(root, "hack", "cel-rule-examples.yaml")) as f:
            examples = yaml.safe_load(f)
        if mode == "--admit":
            return admit(examples, rendered, context)
        return validate_examples(examples, rendered)
    assets = {}
    for path in sorted(glob.glob(os.path.join(root, "chart", "assets", "*.yaml"))):
        with open(path) as f:
            assets[os.path.basename(path)] = yaml.safe_load(f)
    rows, problems = check(assets, rendered)
    problems += report_defaults(rendered)
    return report(rows, problems)


if __name__ == "__main__":
    sys.exit(main(sys.argv))

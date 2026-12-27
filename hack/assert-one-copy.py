#!/usr/bin/env python3
"""One installation per kind and cluster: tests chart/templates/once.yaml without a cluster.

A second copy of this chart is refused at render time, before anything is created (oasgen-provider#1380: the controller takes the
first RestDefinition of its kind by namespace and name, so a refused second copy stays behind and deleting it damages the first).
The refusal reads the CRDs of the enabled kinds, so the table of their plural names must be right, and the decision must be right
in each branch. Nothing else notices when either is wrong: a wrong plural reads "no owner" and the check silently lets a second
copy through.

  1. the kind table lists exactly the kinds of the rd-* templates (36);
  2. (with rendered.json from hack/render_crds.py) it equals the plurals oasgen-render generates, kind by kind;
  3. the decision on fake objects, each case as a verdict rendered by helm;
  4. each branch of the decision, mutated, must turn at least one case red (the cases are not vacuous);
  5. the switch: with checkExistingInstallation false no lookup is made, otherwise it is (every lookup is replaced by a failing call);
  6. the plural comparison itself, on a synthetic rendered.json, must refuse a wrong plural and a missing kind.

Usage: assert-one-copy.py <repo root> [rendered.json]
Needs helm. Exit 1 on any failure.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
rendered_path = sys.argv[2] if len(sys.argv) > 2 else None
failures = []


def fail(msg):
    failures.append(msg)
    print("FAIL " + msg)


def ok(msg):
    print("ok: " + msg)


def read(path):
    with open(os.path.join(root, path)) as f:
        return f.read()


# ---- 1. the table against the templates
helpers = read("chart/templates/_helpers.tpl")
block = re.search(r'define "github-provider-kog\.plurals" -}}\n(.*?)\n\{\{- end -\}\}', helpers, re.S).group(1)
table = dict(re.findall(r"^([A-Za-z]+): ([a-z]+)$", block, re.M))
kinds = set()
for name in sorted(os.listdir(os.path.join(root, "chart/templates"))):
    if name.startswith("rd-"):
        m = re.search(r"^  resource:\n(?:\s*#.*\n)*\s+kind:\s*(\w+)\s*$", read("chart/templates/" + name), re.M)
        if m:
            kinds.add(m.group(1))
if set(table) != kinds:
    fail("the kind table differs from the rd-* templates: %s" % sorted(set(table) ^ kinds))
elif len(kinds) != 36:
    fail("expected 36 kinds, found %d" % len(kinds))
else:
    ok("the kind table lists the 36 kinds of the rd-* templates")


# ---- 2. the table against what oasgen generates
# Kinds rendered only when `kinds` names them: hack/render_crds.py renders the default chart, so they are not in its output.
OPT_IN = set(re.findall(r'"(\w+)"', re.search(r'\$optIn := list (.*?) -\}\}', helpers).group(1)))


def compare_plurals(rendered):
    """kind -> plural of the CRDs oasgen-render produced, against the table. Returns a list of problems."""
    got = {c["spec"]["names"]["kind"]: c["spec"]["names"]["plural"] for c in rendered.get("crds") or []}
    problems = ["%s: the table says %s, oasgen generates %s" % (k, table[k], got[k]) for k in sorted(table) if k in got and got[k] != table[k]]
    problems += ["%s: no CRD was rendered, the table cannot be checked" % k for k in sorted(table) if k not in got and k not in OPT_IN]
    return problems


# ---- 6. the comparison is not blind (synthetic, no renderer needed)
synthetic = {"crds": [{"spec": {"names": {"kind": k, "plural": p}}} for k, p in table.items()]}
if compare_plurals(synthetic):
    fail("the plural comparison refuses a correct table")
wrong = json.loads(json.dumps(synthetic))
wrong["crds"][0]["spec"]["names"]["plural"] += "x"
missing = json.loads(json.dumps(synthetic))
missing["crds"] = [c for c in missing["crds"] if c["spec"]["names"]["kind"] != sorted(set(table) - OPT_IN)[0]]
if not compare_plurals(wrong) or not compare_plurals(missing):
    fail("the plural comparison accepts a wrong plural or a missing kind")
else:
    ok("the plural comparison refuses a wrong plural and a missing kind")

if rendered_path:
    with open(rendered_path) as f:
        problems = compare_plurals(json.load(f))
    if problems:
        for p in problems:
            fail("plural: " + p)
    else:
        ok("the table equals the plurals oasgen-render generates (%d kinds)" % len(set(table) - OPT_IN))
else:
    print("note: no rendered.json given, the table is not compared with oasgen-render here")

# ---- a copy of the chart that helm accepts, with a verdict template next to once.yaml
tmp = tempfile.mkdtemp()
chart = os.path.join(tmp, "chart")
shutil.copytree(os.path.join(root, "chart"), chart)
with open(os.path.join(chart, "Chart.yaml")) as f:
    meta = f.read().replace("CHART_VERSION", "0.0.0-ci")
with open(os.path.join(chart, "Chart.yaml"), "w") as f:
    f.write(meta)
VERDICT = """{{- if .Values.test }}
{{- $owners := include "github-provider-kog.foreignOwners" (dict "root" . "crds" (.Values.test.crds | default dict)) }}
{{- $refused := "" }}
{{- if $owners }}
{{- $refused = include "github-provider-kog.ownerExists" (dict "owners" $owners "restDefinitions" (.Values.test.rds | default list)) }}
{{- end }}
apiVersion: v1
kind: ConfigMap
metadata:
  name: verdict
data:
  verdict: {{ ternary "refused" "allowed" (eq $refused "true") }}
{{- end }}
"""
schema_copy = os.path.join(tmp, "values.schema.json")
shutil.copy(os.path.join(chart, "values.schema.json"), schema_copy)
os.remove(os.path.join(chart, "values.schema.json"))   # the schema is closed; the verdict cases pass a `test` value
with open(os.path.join(chart, "templates", "zz-test.yaml"), "w") as f:
    f.write(VERDICT)


def helm(*args):
    return subprocess.run(["helm", "template", "me", chart, "-n", "ns", *args], capture_output=True, text=True)


def crd(plural, owner, group="github.krateo.io"):
    return {"%s.%s" % (plural, group): {"metadata": {"annotations": {"krateo.io/owned-by-restdefinition": owner}}}}


def rd(ns_name):
    ns, name = ns_name.split("/")
    return {"metadata": {"namespace": ns, "name": name}}


G = "github.krateo.io"
REPO = "repositories"
cases = [
    # name, wanted, kinds, resourceGroup, crds, rds
    ("owner is ours", "allowed", [], G, crd(REPO, "ns/me-repository"), [rd("ns/me-repository")]),
    ("foreign owner, still there", "refused", [], G, crd(REPO, "other/a-repository"), [rd("other/a-repository")]),
    ("same release name, other namespace", "refused", [], G, crd(REPO, "other/me-repository"), [rd("other/me-repository")]),
    ("foreign owner, gone", "allowed", [], G, crd(REPO, "other/a-repository"), [rd("other/b-repository")]),
    ("no annotation", "allowed", [], G, {"%s.%s" % (REPO, G): {"metadata": {"name": REPO}}}, [rd("other/a-repository")]),
    ("no CRD", "allowed", [], G, {}, [rd("other/a-repository")]),
    ("disjoint kinds", "allowed", ["Issue"], G, crd(REPO, "other/a-repository"), [rd("other/a-repository")]),
    ("shared kind", "refused", ["Issue", "Repository"], G, crd(REPO, "other/a-repository"), [rd("other/a-repository")]),
    ("other resourceGroup", "allowed", [], "other.example.org", crd(REPO, "other/a-repository"), [rd("other/a-repository")]),
    ("an irregular plural, foreign", "refused", ["TeamRepo"], G, crd("teamrepoes", "other/a-teamrepo"), [rd("other/a-teamrepo")]),
    ("an irregular plural, ours", "allowed", ["ActionsVariableRepo"], G, crd("actionsvariablerepoes", "ns/me-actionsvariablerepo"), [rd("ns/me-actionsvariablerepo")]),
    ("owner is ours, another kind is foreign", "refused", [], G, {**crd(REPO, "ns/me-repository"), **crd("pullrequests", "other/a-pullrequest")}, [rd("ns/me-repository"), rd("other/a-pullrequest")]),
    ("a stuck second copy beside the owner (we are the owner)", "allowed", [], G, crd(REPO, "ns/me-repository"), [rd("ns/me-repository"), rd("other/second-repository")]),
]


def run():
    """Prints nothing; returns the failed cases."""
    bad = []
    for name, want, ks, group, crds, rds in cases:
        values = os.path.join(tmp, "values.json")
        with open(values, "w") as f:
            json.dump({"kinds": ks, "resourceGroup": group, "test": {"crds": crds, "rds": rds}}, f)
        out = helm("-f", values, "--show-only", "templates/zz-test.yaml")
        got = re.search(r"^  verdict: (\S+)", out.stdout, re.M)
        got = got.group(1) if got else "nothing (%s)" % out.stderr.strip()[:120]
        if got != want:
            bad.append("%s: wanted %s, got %s" % (name, want, got))
    return bad


bad = run()
if bad:
    for b in bad:
        fail(b)
else:
    ok("%d cases" % len(cases))

# ---- 4. each branch, mutated, must turn a case red
hpath = os.path.join(chart, "templates", "_helpers.tpl")
with open(hpath) as f:
    original = f.read()
controls = [
    ("own owner not excluded", 'if and $owner (ne $owner $me)', "if $owner"),
    ("no annotation read as an owner", '"krateo.io/owned-by-restdefinition" "" $crd', '"krateo.io/owned-by-restdefinition" "other/a-repository" $crd'),
    ("gone owner counted", "{{- $exists -}}\n{{- end -}}", "true\n{{- end -}}"),
    ("live owner ignored", '{{- $exists = "true" -}}', ""),
    ("kinds ignored", 'if include "github-provider-kog.kindEnabled" (list $root $kind)', "if true"),
    ("resourceGroup ignored", "$plural $root.Values.resourceGroup", '$plural "github.krateo.io"'),
]
for name, old, new in controls:
    mutated = original.replace(old, new)
    if mutated == original:
        fail("control '%s' changed nothing" % name)
        continue
    with open(hpath, "w") as f:
        f.write(mutated)
    red = run()
    if red:
        ok("control '%s' is red: %s" % (name, ", ".join(r.split(":")[0] for r in red)))
    else:
        fail("control '%s' left every case green" % name)
with open(hpath, "w") as f:
    f.write(original)

# ---- 5. the switch: lookups only when checkExistingInstallation is not false
os.remove(os.path.join(chart, "templates", "zz-test.yaml"))
shutil.copy(schema_copy, os.path.join(chart, "values.schema.json"))
once_path = os.path.join(chart, "templates", "once.yaml")
with open(once_path) as f:
    once = f.read()
nolookup = re.sub(r'\(lookup [^)]*\)', '(fail "lookup-called")', once)
nolookup = re.sub(r':= lookup .* \}\}', ':= fail "lookup-called" }}', nolookup)
if re.search(r'(\(|:= )lookup "', nolookup):
    fail("a lookup in once.yaml was not replaced")
for path in os.listdir(os.path.join(chart, "templates")):
    if path != "once.yaml" and re.search(r'(\(|:= )lookup "', open(os.path.join(chart, "templates", path)).read()):
        fail("a lookup outside once.yaml: " + path)


def switch():
    bad = []
    for name, value, want in [("default", None, "lookup"), ("true", "true", "lookup"), ("false", "false", "no-lookup"), ("absent, as after --reuse-values", None, "lookup")]:
        args = ["--set", "checkExistingInstallation=" + value] if value else []
        out = helm(*args)
        got = "no-lookup"
        if out.returncode:
            got = "lookup" if "lookup-called" in out.stderr else "another error: " + out.stderr.strip()[:200]
        if got != want:
            bad.append("switch %s: wanted %s, got %s" % (name, want, got))
    return bad


with open(once_path, "w") as f:
    f.write(nolookup)
bad = switch()
if bad:
    for b in bad:
        fail(b)
else:
    ok("4 switch cases, lookups only when the switch is not false")
mutated = nolookup.replace('if ne (toString .Values.checkExistingInstallation) "false"', "if true")
if mutated == nolookup:
    fail("control 'switch ignored' changed nothing")
else:
    with open(once_path, "w") as f:
        f.write(mutated)
    red = switch()
    if red:
        ok("control 'switch ignored' is red: %s" % ", ".join(r.split(":")[0] for r in red))
    else:
        fail("control 'switch ignored' left every case green")

# ---- the real chart renders with the check on and no cluster (helm template: lookups return nothing)
with open(once_path, "w") as f:
    f.write(once)
out = helm()
if out.returncode or out.stdout.count("\nkind: RestDefinition") + out.stdout.startswith("kind: RestDefinition") < 35:
    fail("the chart does not render 35 RestDefinitions with the check on: " + out.stderr.strip()[:200])
else:
    ok("helm template without a cluster renders the 35 RestDefinitions")

shutil.rmtree(tmp, ignore_errors=True)
if failures:
    print("\n%d failure(s)" % len(failures))
    sys.exit(1)
print("one-copy check passed")

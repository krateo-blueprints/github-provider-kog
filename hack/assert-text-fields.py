#!/usr/bin/env python3
"""Text values are checked and quoted.

Every string value of the two charts must

  - come back from the rendered YAML exactly as it was given, as text, also when it looks like a number, a boolean or a
    comment (rendered without the schema, so that this tests the template and not the pattern);
  - have a `pattern` in values.schema.json that refuses such a text where a name is expected.

A string value that is new in a schema fails here until it is listed in FIELDS.

Usage: assert-text-fields.py <repo root>
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

import yaml

root = sys.argv[1] if len(sys.argv) > 1 else "."
# Each text would be read as something else, or cut short, if it were written without quotes.
TEXTS = ["123", "true", "a # b", "a: b"]
NOT_A_NAME = "not a name"

token = lambda d: d["spec"]["authentication"]["bearer"]["tokenRef"]  # noqa: E731
# chart -> value -> (how to read it back, the kind of object it is in, a text the schema must refuse)
FIELDS = {
    "chart": {
        "resourceGroup": (lambda d: d["spec"]["resourceGroup"], "RestDefinition", NOT_A_NAME),
        "githubBaseUrl": (lambda d: d["spec"]["serverURL"], "RestDefinition", NOT_A_NAME),
    },
    "config-chart": {
        "resourceGroup": (lambda d: d["apiVersion"][: -len("/v1alpha1")], "Configuration", NOT_A_NAME),
        "configurationName": (lambda d: d["metadata"]["name"], "Configuration", NOT_A_NAME),
        "secretName": (lambda d: token(d)["name"], "Configuration", NOT_A_NAME),
        "secretKey": (lambda d: token(d)["key"], "Configuration", NOT_A_NAME),
    },
}


# helm refuses the CHART_VERSION placeholder, so copies with a version in it are rendered.
work = tempfile.TemporaryDirectory()
for c in FIELDS:
    shutil.copytree(os.path.join(root, c), os.path.join(work.name, c))
    meta = os.path.join(work.name, c, "Chart.yaml")
    with open(meta) as f:
        stamped = f.read().replace("CHART_VERSION", "0.0.0")
    with open(meta, "w") as f:
        f.write(stamped)


def helm(chart, values, *flags):
    with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
        json.dump(values, f)
        f.flush()
        return subprocess.run(["helm", "template", "r", os.path.join(work.name, chart), "-n", "ns", "-f", f.name, *flags],
                              capture_output=True, text=True)


errors, checked = [], 0
for chart, fields in FIELDS.items():
    schema = json.load(open(os.path.join(root, chart, "values.schema.json")))["properties"]
    strings = {k for k, v in schema.items() if v.get("type") == "string"}
    if strings != set(fields):
        errors.append("%s: string values %s, listed here %s" % (chart, sorted(strings), sorted(fields)))
        continue
    # every kind, by name: an empty `kinds` leaves the opt-in ones out
    kinds = schema["kinds"]["items"]["enum"]
    plain = helm(chart, {"kinds": kinds})
    if plain.returncode:
        sys.exit("%s does not render with its defaults: %s" % (chart, plain.stderr))
    for name, (read, kind, bad) in fields.items():
        if "pattern" not in schema[name]:
            errors.append("%s: %s has no pattern in values.schema.json" % (chart, name))
        r = helm(chart, {"kinds": kinds, name: bad})
        if r.returncode == 0 or name not in r.stderr:
            errors.append("%s: the schema accepts %s=%r" % (chart, name, bad))
        for text in TEXTS:
            r = helm(chart, {"kinds": kinds, name: text}, "--skip-schema-validation")
            if r.returncode:
                errors.append("%s: %s=%r does not render: %s" % (chart, name, text, r.stderr.strip()))
                continue
            try:
                docs = [d for d in yaml.safe_load_all(r.stdout) if d and d["kind"].endswith(kind)]
                got = [read(d) for d in docs]
            except (yaml.YAMLError, KeyError, TypeError) as e:
                errors.append("%s: %s=%r is not read back: %s" % (chart, name, text, type(e).__name__))
                continue
            if len(got) != len(kinds):
                sys.exit("%s rendered %d %s objects for %d kinds: the check is broken, not the chart clean" % (chart, len(got), kind, len(kinds)))
            wrong = [g for g in got if g != text]
            if wrong:
                errors.append("%s: %s=%r comes back as %r in %d of %d objects" % (chart, name, text, wrong[0], len(wrong), len(got)))
            checked += len(got)

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("ok: %d values read back unchanged, %d string values with a pattern" % (checked, sum(map(len, FIELDS.values()))))

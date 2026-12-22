#!/usr/bin/env python3
"""The config chart must render Configurations the main chart actually generates.

config-chart/ renders one Configuration per entry of its `kinds` value, and those kinds exist only because
oasgen generates them from chart/. The two charts share no code, so a renamed kind or a changed auth scheme
in chart/assets would leave the config chart rendering objects with no CRD, or with a field the CRD does
not have. Only a cluster would report that, and only after the component had started failing.

It checks that the config chart's `kinds` enum equals the main chart's `kinds` enum, that the default is
[Repository, PullRequest], and that every kind of the enum renders a bearer Configuration of chart/.

Usage: assert-config-chart.py <repo root>
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

import yaml

root = sys.argv[1] if len(sys.argv) > 1 else "."
NAMESPACE = "assert-ns"
errors = []

schema = json.load(open(os.path.join(root, "chart", "values.schema.json")))
known = set(schema["properties"]["kinds"]["items"]["enum"])
group = schema["properties"]["resourceGroup"]["default"]

cfg_schema = json.load(open(os.path.join(root, "config-chart", "values.schema.json")))
cfg_kinds = cfg_schema["properties"].get("kinds", {})
cfg_enum = cfg_kinds.get("items", {}).get("enum", [])
if sorted(cfg_enum) != sorted(known) or len(cfg_enum) != len(set(cfg_enum)):
    errors.append(f"config-chart kinds enum differs from chart/'s: {sorted(set(cfg_enum) ^ known)}")
if cfg_kinds.get("type") != "array" or cfg_kinds.get("items", {}).get("type") != "string":
    errors.append("config-chart kinds is not an array of strings")
if cfg_kinds.get("uniqueItems") is not True or cfg_kinds.get("minItems") != 1:
    errors.append("config-chart kinds must set uniqueItems: true and minItems: 1")
DEFAULT = ["Repository", "PullRequest"]
if cfg_kinds.get("default") != DEFAULT:
    errors.append(f"config-chart kinds default is {cfg_kinds.get('default')}, not {DEFAULT}")


def render(chart_dir, *extra):
    return [
        d
        for d in yaml.safe_load_all(
            subprocess.run(
                ["helm", "template", "x", chart_dir, "-n", NAMESPACE, *extra],
                check=True,
                capture_output=True,
                text=True,
            ).stdout
        )
        if d
    ]


# helm refuses the CHART_VERSION placeholder, so render a copy with a version in it.
with tempfile.TemporaryDirectory() as tmp:
    chart = os.path.join(tmp, "config-chart")
    shutil.copytree(os.path.join(root, "config-chart"), chart)
    meta = os.path.join(chart, "Chart.yaml")
    text = open(meta).read().replace("CHART_VERSION", "0.0.0")
    open(meta, "w").write(text)
    docs = render(chart)
    # Every kind the enum allows must render too, so a kind the template cannot render fails here.
    all_docs = render(chart, "--set", "kinds={" + ",".join(cfg_enum) + "}") if cfg_enum else []

kinds = sorted(d["kind"] for d in docs)
if kinds != ["PullRequestConfiguration", "RepositoryConfiguration"]:
    errors.append(f"rendered kinds are {kinds}")
if sorted(d["kind"] for d in all_docs) != sorted(f"{k}Configuration" for k in cfg_enum):
    errors.append("rendering every enum kind did not give one Configuration per kind")

for doc in all_docs:
    kind = doc["kind"]
    base = kind[: -len("Configuration")]
    if base not in known:
        errors.append(f"{kind}: {base} is not a kind of chart/")
        continue

    asset = yaml.safe_load(open(os.path.join(root, "chart", "assets", f"{base.lower()}.yaml")))
    schemes = asset["components"]["securitySchemes"].values()
    if [s.get("scheme") for s in schemes] != ["bearer"]:
        errors.append(f"{kind}: the {base} asset is not bearer-only, so spec.authentication.bearer is wrong")

    if doc["apiVersion"] != f"{group}/v1alpha1":
        errors.append(f"{kind}: apiVersion {doc['apiVersion']}")

    ref = doc["spec"]["authentication"]["bearer"]["tokenRef"]
    if doc["metadata"]["namespace"] != NAMESPACE or ref["namespace"] != NAMESPACE:
        errors.append(f"{kind}: not in the release namespace")

for error in errors:
    print(f"FAIL {error}")
if errors:
    sys.exit(1)
print(f"OK: default {len(docs)} Configurations; all {len(all_docs)} enum kinds render, each a bearer kind of chart/")

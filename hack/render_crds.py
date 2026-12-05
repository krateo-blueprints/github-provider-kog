#!/usr/bin/env python3
"""Render the chart's RestDefinitions through a running oasgen-render and write the result as JSON
(plus an `assets` map, RestDefinition -> asset file names).

Builds the request from `helm template`: the RestDefinitions plus the text of the ConfigMap keys
their oasPath names. Nothing is applied anywhere. The output has the keys oasgen-render answers
with: crds, configurationCrds, errors.

The renderer is the oasgen-provider image run with `--entrypoint /bin/oasgen-render`; it serves
HTTP on :8081 (healthz at /healthz). Point RENDER_URL at it (default http://127.0.0.1:8081).

Usage: render_crds.py <repo root> <out.json>
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request

import yaml

root = sys.argv[1] if len(sys.argv) > 1 else "."
out = sys.argv[2] if len(sys.argv) > 2 else "rendered.json"
url = os.environ.get("RENDER_URL", "http://127.0.0.1:8081")

# helm refuses the CHART_VERSION placeholder, so render a copy with a version in it.
with tempfile.TemporaryDirectory() as tmp:
    chart = os.path.join(tmp, "chart")
    shutil.copytree(os.path.join(root, "chart"), chart)
    meta = os.path.join(chart, "Chart.yaml")
    text = open(meta).read().replace("CHART_VERSION", "0.0.0").replace("APP_VERSION", "0.0.0")
    open(meta, "w").write(text)
    rendered = subprocess.run(
        ["helm", "template", "github-provider-kog", chart, "-n", "krateo-system"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
docs = [d for d in yaml.safe_load_all(rendered) if d]

configmaps = {
    (d["metadata"].get("namespace", "krateo-system"), d["metadata"]["name"]): d.get("data") or {}
    for d in docs
    if d["kind"] == "ConfigMap"
}
rds = [d for d in docs if d["kind"] == "RestDefinition"]

oas = {}
assets = {}  # "namespace/name" of each RestDefinition -> the asset file names it reads
for rd in rds:
    spec = rd["spec"]
    paths = {spec["oasPath"]}
    paths.update(v["oasPath"] for v in spec["resource"].get("verbsDescription", []) if v.get("oasPath"))
    assets["%s/%s" % (rd["metadata"].get("namespace", "krateo-system"), rd["metadata"]["name"])] = sorted(
        p.rsplit("/", 1)[1] for p in paths
    )
    for path in paths:
        namespace, name, key = path[len("configmap://"):].split("/", 2)
        oas[path] = configmaps[(namespace, name)][key]

request = urllib.request.Request(
    url + "/render",
    json.dumps({"restDefinitions": rds, "oas": oas}).encode(),
    {"Content-Type": "application/json"},
)
response = json.load(urllib.request.urlopen(request, timeout=120))
# Not part of oasgen-render's answer: which asset files each RestDefinition read, so a check can tie
# an asset to the CRD it produced (the CRD names its RestDefinition in krateo.io/owned-by-restdefinition).
response["assets"] = assets
with open(out, "w") as f:
    json.dump(response, f, indent=1)

print("restdefinitions: %d, crds: %d, configurationCrds: %d"
      % (len(rds), len(response.get("crds") or []), len(response.get("configurationCrds") or [])))
for e in response.get("errors") or []:
    print("  %s %s %s: %s" % (e.get("severity"), e.get("restDefinition"), e.get("field"), str(e.get("message"))[:300]))

#!/usr/bin/env bash
# floor-runtime.sh: does the oasgen-provider version this chart DECLARES behave, at RUNTIME, the way the chart needs?
#
# hack/floor-admit.sh proves only that the declared floor ADMITS the chart's RestDefinitions. The 1.8.6
# part of the floor (implied by the declared 1.14.0) is behaviour admission cannot see: chart/assets/branchprotection.yaml has no
# `enforce_admins` default, so a BranchProtection with only configurationRef/owner/repo/branch assembles an
# EMPTY body, and rest-dynamic-controller below 1.8.6 skips the create/update `requestTransform` on an empty
# body. The empty map is then suppressed, the PUT goes out WITHOUT a body, and GitHub answers 422 on every
# retry: the CR is never Ready. From 1.8.6 the transform runs and the body is four explicit nulls.
# 1.8.5 and 1.8.6 render byte-identical CRDs, so this needs a controller actually running. This script is
# that measurement (docs/log.md, 2026-12-06), as a guard.
#
#   hack/floor-runtime.sh --context kind-<name> [<repo root>]
#
# 1. reads the floor: the lowest `>=` bound of krateo.io/requires-oasgen-provider in chart/Chart.yaml
#    (fails loudly if it cannot be parsed), exactly as floor-admit.sh does;
# 2. installs oasgen-provider-crds and oasgen-provider at the floor, then THIS chart rendered from the repo with
#    only the BranchProtection kind (`kinds`) and githubBaseUrl pointing at a fake GitHub in the cluster
#    (hack/fake-github.py, stdlib only, recorded requests, 422 for a PUT without the four required members);
# 3. creates one BranchProtection with only configurationRef/owner/repo/branch and requires (a) the first PUT's
#    body to parse to exactly {enforce_admins, required_pull_request_reviews, required_status_checks,
#    restrictions}, all null, and (b) the CR to reach Ready=True within READY_TIMEOUT seconds;
# 4. negative control proving the guard sees THIS bug: the same flow on oasgen-provider $NEG_VERSION must show a
#    PUT with no body (or `{}`) and a 422 from the fake, and the CR must NOT become Ready; otherwise it exits 1
#    with "floor-runtime guard blind". NEG_VERSION must stay the newest release BELOW 1.8.6 (the fix is 1.8.6,
#    oasgen-provider#1132). Raise it never past that: if the chart stops relying on the empty-body transform
#    (a default is added back to the asset), the bug no longer exists to be seen, so drop this script with it.
#
# Why http: the fake is served as http://<service>.<ns>.svc.cluster.local:8080. rest-dynamic-controller's host
# policy permits the hosts the OAS document names WITH THEIR OWN SCHEME, cleartext included, and
# spec.serverURL replaces the document's servers[0] before the policy is built, so githubBaseUrl is itself the
# permitted host and rdc.endpointAllowlist needs no entry. A ClusterIP is RFC1918, which the policy allows (only
# loopback, link-local, multicast and unspecified are refused), so no TLS, no certificate and no skip-verify
# setting is involved. The credential is the literal dummy-not-a-credential and never leaves the cluster.
#
# READY_TIMEOUT is 300 s: rest-dynamic-controller resyncs every 3 minutes (REST_CONTROLLER_RESYNC_INTERVAL
# default) and caps its error retry at 90 s (REST_CONTROLLER_MAX_ERROR_RETRY_INTERVAL), so a create that needs
# one extra pass to be observed is still inside 180 s + 90 s, plus margin. The waits poll and return at the
# first success; only a failure costs the whole bound.
#
# It installs and removes real things (oasgen-provider, CRDs, namespaces, a Deployment) so it refuses, before any
# kubectl call, unless --context starts with `kind-` (exit 2) and passes that context on every call. It removes
# everything it created after each arm and on exit, so the next arm and the next CI step start clean. It first
# deletes the github.krateo.io CRDs an earlier CI step (assert-cel-rules.py --admit) left in the same cluster,
# because oasgen must own the CRDs it generates.
# Needs helm, kubectl, python3 with pyyaml and network access to ghcr.io and docker.io. Exit: 0 pass, 1 guard
# failed, 2 instrument or usage error.
set -euo pipefail
export LC_ALL=C

NEG_VERSION="1.8.5"       # newest oasgen-provider release without the empty-body transform fix (1.8.6); see the header
READY_TIMEOUT=300
INFRA_TIMEOUT=300
CRD_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider-crds"
OASGEN_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider"
# python:3.12-alpine, multi-arch index digest; the fake only needs the stdlib
FAKE_IMAGE="docker.io/library/python:3.12-alpine@sha256:c5ba3deef00c7758561a0f03c26f44f10589263d40e732b8748e0d1f38f6dd89"
NS="krateo-system"
FAKE_NS="kog-floor-runtime-fake"
RELEASE="github-provider-kog"
GROUP="github.krateo.io"
FAKE_URL="http://fake-github.${FAKE_NS}.svc.cluster.local:8080"
CR_NAME="floor-runtime"
OWNER="floor-owner" REPO="floor-repo" BRANCH="main"

context="" root="."
while [ $# -gt 0 ]; do
  case "$1" in
    --context) context="${2:-}"; shift 2 ;;
    -*) echo "exit 2: unknown option $1" >&2; exit 2 ;;
    *) root="$1"; shift ;;
  esac
done
case "$context" in
  kind-?*) ;;
  *) echo "exit 2: floor-runtime installs oasgen-provider for real and needs --context kind-<name>, got '$context'; refusing" >&2; exit 2 ;;
esac
K=(kubectl --context "$context")
H=(--kube-context "$context")

work="$(mktemp -d)"
made_ns=0      # 1 when this script created $NS (then it removes it again)

# ---- teardown: remove everything an arm (or the script) created; each step tolerates "already gone"
teardown() {
  local rc=0 r
  "${K[@]}" -n "$NS" delete "branchprotections.$GROUP" --all --wait=true --timeout=60s >/dev/null 2>&1 || {
    # a CR whose delete cannot finish (the 1.8.5 CR has no remote object to find) is ours and throwaway: strip its finalizers
    for r in $("${K[@]}" -n "$NS" get "branchprotections.$GROUP" -o name 2>/dev/null); do
      "${K[@]}" -n "$NS" patch "$r" --type=merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1 || true
    done
    "${K[@]}" -n "$NS" delete "branchprotections.$GROUP" --all --wait=true --timeout=60s >/dev/null 2>&1 || true
  }
  "${K[@]}" -n "$NS" delete "branchprotectionconfigurations.$GROUP" --all --ignore-not-found --wait=true --timeout=60s >/dev/null 2>&1 || true
  "${K[@]}" -n "$NS" delete secret floor-runtime-token --ignore-not-found >/dev/null 2>&1 || true
  # helm uninstall in reverse install order: the chart (RestDefinition), then oasgen-provider, then its CRDs
  for r in github-provider-kog oasgen-provider oasgen-provider-crds; do
    helm "${H[@]}" -n "$NS" uninstall "$r" --wait --timeout 180s >/dev/null 2>&1 || true
  done
  # what oasgen generated for the RestDefinition, if its own cleanup did not run or did not finish
  "${K[@]}" delete crd "branchprotections.$GROUP" "branchprotectionconfigurations.$GROUP" --ignore-not-found --wait=true --timeout=60s >/dev/null 2>&1 || true
  "${K[@]}" delete crd restdefinitions.ogen.krateo.io --ignore-not-found --wait=true --timeout=60s >/dev/null 2>&1 || true
  "${K[@]}" delete namespace "$FAKE_NS" --ignore-not-found --wait=true --timeout=120s >/dev/null 2>&1 || true
  return $rc
}
cleanup() {
  teardown
  if [ "$made_ns" = 1 ]; then
    "${K[@]}" delete namespace "$NS" --ignore-not-found --wait=true --timeout=120s >/dev/null 2>&1 || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

# ---- 1. the floor
floor="$(python3 -I - "$root/chart/Chart.yaml" <<'PY'
import re, sys, yaml
meta = yaml.safe_load(open(sys.argv[1]))
raw = str((meta.get("annotations") or {}).get("krateo.io/requires-oasgen-provider", "")).strip()
floors = []
for term in [t.strip() for t in raw.split(",") if t.strip()]:
    m = re.match(r"^(>=|!=)\s*(\d+)\.(\d+)\.(\d+)$", term)
    if not m:
        sys.exit("cannot parse term %r of krateo.io/requires-oasgen-provider %r" % (term, raw))
    if m.group(1) == ">=":
        floors.append(tuple(int(x) for x in m.groups()[1:]))
if not floors:
    sys.exit("krateo.io/requires-oasgen-provider %r has no `>=` bound" % raw)
print(".".join(str(x) for x in min(floors)))
PY
)" || { echo "exit 2: could not read the oasgen-provider floor from $root/chart/Chart.yaml" >&2; exit 2; }
[ -n "$floor" ] || { echo "exit 2: empty floor" >&2; exit 2; }
echo "floor parsed: oasgen-provider >= $floor (krateo.io/requires-oasgen-provider in chart/Chart.yaml)"

# the chart, as floor-admit.sh renders it
mkdir "$work/chart"
cp -R "$root/chart/." "$work/chart/"
sed -i.bak -e 's/CHART_VERSION/0.0.0/g' -e 's/APP_VERSION/0.0.0/g' "$work/chart/Chart.yaml"
rm -f "$work/chart/Chart.yaml.bak"
[ -f "$root/hack/fake-github.py" ] || { echo "exit 2: $root/hack/fake-github.py not found" >&2; exit 2; }

# a cluster that already runs an oasgen-provider is not ours to replace
if "${K[@]}" get crd restdefinitions.ogen.krateo.io >/dev/null 2>&1; then
  echo "exit 2: restdefinitions.ogen.krateo.io already exists in $context; floor-runtime needs a kind cluster without oasgen-provider" >&2
  exit 2
fi
if helm "${H[@]}" -n "$NS" status oasgen-provider >/dev/null 2>&1; then
  echo "exit 2: a helm release oasgen-provider already exists in $NS of $context" >&2; exit 2
fi
leftover="$("${K[@]}" get crd -o name 2>/dev/null | grep -E "\.${GROUP//./\\.}\$" || true)"
if [ -n "$leftover" ]; then
  echo "removing CRDs of group $GROUP left by an earlier step (oasgen must own the CRDs it generates):"
  echo "$leftover" | sed 's/^/  /'
  # shellcheck disable=SC2086
  "${K[@]}" delete $leftover --wait=true --timeout=120s >/dev/null
fi

if ! "${K[@]}" get namespace "$NS" >/dev/null 2>&1; then
  "${K[@]}" create namespace "$NS" >/dev/null
  made_ns=1
fi

# the fake GitHub, in its own namespace, from the checked-in script
fake_up() {
  "${K[@]}" delete namespace "$FAKE_NS" --ignore-not-found --wait=true --timeout=120s >/dev/null
  "${K[@]}" create namespace "$FAKE_NS" >/dev/null
  "${K[@]}" -n "$FAKE_NS" create configmap fake-github --from-file=fake-github.py="$root/hack/fake-github.py" >/dev/null
  "${K[@]}" apply -f - >/dev/null <<YAML
apiVersion: apps/v1
kind: Deployment
metadata: {name: fake-github, namespace: $FAKE_NS}
spec:
  replicas: 1
  selector: {matchLabels: {app: fake-github}}
  template:
    metadata: {labels: {app: fake-github}}
    spec:
      containers:
        - name: fake
          image: $FAKE_IMAGE
          command: ["python3", "-I", "/app/fake-github.py", "8080"]
          ports: [{containerPort: 8080}]
          readinessProbe: {httpGet: {path: /__requests, port: 8080}, periodSeconds: 2}
          volumeMounts: [{name: app, mountPath: /app}]
      volumes: [{name: app, configMap: {name: fake-github}}]
---
apiVersion: v1
kind: Service
metadata: {name: fake-github, namespace: $FAKE_NS}
spec:
  selector: {app: fake-github}
  ports: [{port: 8080, targetPort: 8080}]
YAML
  "${K[@]}" -n "$FAKE_NS" rollout status deployment/fake-github --timeout="${INFRA_TIMEOUT}s" >/dev/null
}
recorded() {  # the fake's recorded requests, JSON, through the apiserver service proxy
  "${K[@]}" get --raw "/api/v1/namespaces/$FAKE_NS/services/fake-github:8080/proxy/__requests"
}
print_requests() {
  recorded 2>/dev/null | python3 -I -c '
import json, sys
for r in json.load(sys.stdin):
    print("  %-6s %s body_present=%s body=%s -> %s" % (r["method"], r["path"], r["body_present"], r["body"] or "-", r["status"]))
' || echo "  (could not read the fake's record)"
}
dump_cluster() {
  echo "--- BranchProtection:"; "${K[@]}" -n "$NS" get "branchprotections.$GROUP" -o yaml 2>&1 | tail -40 || true
  echo "--- controller logs:"
  "${K[@]}" -n "$NS" logs -l "app.kubernetes.io/instance" --tail=30 --prefix 2>&1 | grep -i -E "branchprotection|error|refus" | tail -30 || true
  echo "--- pods:"; "${K[@]}" -n "$NS" get pods 2>&1 || true
}

# $1 = oasgen-provider version. Sets: first_put (JSON of the first PUT or ""), n_422, n_put_nobody, ready (1/0)
arm() {
  local ver="$1" deadline now seen
  echo "=== oasgen-provider $ver"
  fake_up
  helm "${H[@]}" -n "$NS" install oasgen-provider-crds "$CRD_CHART" --version "$ver" --wait --timeout "${INFRA_TIMEOUT}s" >/dev/null
  "${K[@]}" wait --for=condition=Established --timeout=60s crd/restdefinitions.ogen.krateo.io >/dev/null
  helm "${H[@]}" -n "$NS" install oasgen-provider "$OASGEN_CHART" --version "$ver" --wait --timeout "${INFRA_TIMEOUT}s" >/dev/null
  helm "${H[@]}" -n "$NS" install "$RELEASE" "$work/chart" \
    --set 'kinds={BranchProtection}' --set-string "githubBaseUrl=$FAKE_URL" >/dev/null
  # oasgen generates the CRDs and starts one rest-dynamic-controller for the RestDefinition
  deadline=$(( $(date +%s) + INFRA_TIMEOUT ))
  until "${K[@]}" get crd "branchprotections.$GROUP" "branchprotectionconfigurations.$GROUP" >/dev/null 2>&1; do
    [ "$(date +%s)" -lt "$deadline" ] || { echo "exit 2: oasgen-provider $ver did not generate the BranchProtection CRDs in ${INFRA_TIMEOUT}s" >&2; dump_cluster >&2; exit 2; }
    sleep 3
  done
  "${K[@]}" wait --for=condition=Established --timeout=60s "crd/branchprotections.$GROUP" "crd/branchprotectionconfigurations.$GROUP" >/dev/null
  until "${K[@]}" -n "$NS" wait --for=condition=Ready "restdefinition/${RELEASE}-branchprotection" --timeout=10s >/dev/null 2>&1; do
    [ "$(date +%s)" -lt "$deadline" ] || { echo "exit 2: RestDefinition ${RELEASE}-branchprotection not Ready in ${INFRA_TIMEOUT}s" >&2; dump_cluster >&2; exit 2; }
  done
  "${K[@]}" apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Secret
metadata: {name: floor-runtime-token, namespace: $NS}
stringData: {token: dummy-not-a-credential}
---
apiVersion: $GROUP/v1alpha1
kind: BranchProtectionConfiguration
metadata: {name: floor-runtime-config, namespace: $NS}
spec:
  authentication:
    bearer:
      tokenRef: {name: floor-runtime-token, namespace: $NS, key: token}
YAML
  # one BranchProtection with ONLY configurationRef/owner/repo/branch
  "${K[@]}" apply -f - >/dev/null <<YAML
apiVersion: $GROUP/v2022-11-28
kind: BranchProtection
metadata: {name: $CR_NAME, namespace: $NS}
spec:
  configurationRef: {name: floor-runtime-config, namespace: $NS}
  owner: $OWNER
  repo: $REPO
  branch: $BRANCH
YAML
  # poll for the outcome both arms care about: a Ready CR, or a PUT without a body answered 422
  deadline=$(( $(date +%s) + READY_TIMEOUT ))
  ready=0
  while :; do
    if [ "$("${K[@]}" -n "$NS" get "branchprotections.$GROUP/$CR_NAME" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = "True" ]; then ready=1; break; fi
    now="$(date +%s)"; [ "$now" -lt "$deadline" ] || break
    if [ "$ver" = "$NEG_VERSION" ]; then  # the control needs no Ready wait once it has seen the bug
      seen="$(recorded 2>/dev/null | python3 -I -c '
import json, sys
r = json.load(sys.stdin)
print(int(any(x["method"] == "PUT" and x["status"] == 422 for x in r)))' || echo 0)"
      [ "$seen" = "1" ] && break
    fi
    sleep 5
  done
  recorded >"$work/rec-$ver.json"
  python3 -I - "$work/rec-$ver.json" "$work/summary-$ver" <<'PY'
import json, sys
rec = json.load(open(sys.argv[1]))
puts = [r for r in rec if r["method"] == "PUT" and r["path"].endswith("/protection")]
first = puts[0] if puts else None
n422 = sum(1 for r in puts if r["status"] == 422)
nobody = sum(1 for r in puts if (not r["body_present"]) or r["body"].strip() in ("", "{}"))
with open(sys.argv[2], "w") as f:
    f.write("%s\t%d\t%d\t%d\n" % (json.dumps(first["body"]) if first else "", len(puts), n422, nobody))
PY
  IFS=$'\t' read -r first_put_json n_put n_422 n_put_nobody <"$work/summary-$ver"
  echo "recorded requests ($ver):"; print_requests
  echo "oasgen-provider $ver: ready=$ready, PUTs=$n_put, PUTs answered 422=$n_422, PUTs without a body (or {})=$n_put_nobody"
  teardown
  # the next arm starts from a cluster without oasgen
  if "${K[@]}" get crd restdefinitions.ogen.krateo.io >/dev/null 2>&1; then
    echo "exit 2: teardown after $ver left restdefinitions.ogen.krateo.io behind" >&2; exit 2
  fi
}

# does the first PUT's body parse to exactly the four required members, all null?
first_put_ok() {
  python3 -I - "$1" <<'PY'
import json, sys
body = json.loads(sys.argv[1]) if sys.argv[1] else ""
want = {"enforce_admins", "required_pull_request_reviews", "required_status_checks", "restrictions"}
try:
    d = json.loads(body)
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(d, dict) and set(d) == want and all(v is None for v in d.values()) else 1)
PY
}

# ---- 2 and 3: the declared floor
arm "$floor"
if [ -z "$first_put_json" ]; then
  echo "FAIL: oasgen-provider $floor sent no PUT /repos/$OWNER/$REPO/branches/$BRANCH/protection at all." >&2
  dump_cluster >&2; exit 1
fi
if ! first_put_ok "$first_put_json"; then
  echo "FAIL: at the declared floor $floor the first create PUT body was $first_put_json, want exactly the four members enforce_admins, required_pull_request_reviews, required_status_checks, restrictions, all null." >&2
  echo "Raise krateo.io/requires-oasgen-provider (and the description, README and docs) or change the chart." >&2
  exit 1
fi
if [ "$ready" != "1" ]; then
  echo "FAIL: at the declared floor $floor the BranchProtection was not Ready=True within ${READY_TIMEOUT}s." >&2
  exit 1
fi
echo "floor $floor: first PUT body = four nulls, BranchProtection Ready=True: PASS"

# ---- 4: the same flow on $NEG_VERSION must show the bug, or the guard cannot see this class of bug
arm "$NEG_VERSION"
if [ "$ready" = "1" ] || [ "$n_put_nobody" -lt 1 ] || [ "$n_422" -lt 1 ] || first_put_ok "$first_put_json"; then
  echo "FAIL: floor-runtime guard blind: oasgen-provider $NEG_VERSION must send a PUT with no body (or {}), get a 422 from the fake and never become Ready; it showed ready=$ready, PUTs without a body=$n_put_nobody, 422s=$n_422, first body=$first_put_json." >&2
  exit 1
fi
echo "negative control $NEG_VERSION: PUT without a body, 422 from the fake, never Ready (the guard sees the bug)"
echo "floor-runtime: PASS"

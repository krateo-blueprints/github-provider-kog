#!/usr/bin/env bash
# crp: oasgen-provider's Ready reason CreateRefusedPersistently, measured against its REAL clock (krateo-blueprints/github-provider-kog#188).
# Per upstream (rest-dynamic-controller create_refusal_report.go / create_refused_persistently.go, oasgen-provider 0.96.0, PR #940):
#   - the clock is the annotation krateo.io/create-refused-since (RFC3339), stamped at the first refused create;
#   - it is written once and never rewritten or cleared (the writer is guarded by "annotation empty");
#   - absent means "not yet"; Ready=True vetoes the report; a later krateo.io/external-create-succeeded makes the stamp historical;
#   - the period is one hour (DefaultCreateRefusalReportAfter), wall clock.
# So the hour is NOT anchored on Ready's lastTransitionTime. This layer measures that against a FAKE GitHub (fake.py, a pod, standard
# library only): no real GitHub, no real credential (the Secret holds the literal dummy-not-a-credential). It installs two kinds of this
# chart from the checkout (DeployKey, PullRequest) and runs three CRs for the whole hour, sampled every 10 s:
#   dk-refuse  DeployKey on repo refuse-dk: the fake answers every create POST 422 (a create the vendor refuses on content).
#   pr-refuse  PullRequest on repo refuse-pr: every create 422 too. It exists for E4: a DeployKey has no findby, so its observe never calls
#              the vendor and no observe error can be provoked on it. PullRequest's findby (a listing GET) runs on every observe.
#   dk-ok      DeployKey on repo ok-dk: creates accepted from the start (the control).
# Expectations, as EXPECT lines (judged by analyze.py; the tolerances are stated and justified there):
#   E1   the stamp appears, within one reconcile of the first refused POST in the fake's own log.
#   E2   the stamp never changes and is never cleared, over the whole run (sampled every 10 s, also after E5).
#   E3a  CreateRefusedPersistently is not reported before stamp + 3600 s.   E3b  it is reported within 900 s after that (delta and POST
#        count recorded as INFO).
#   E4a  mid-window the fake answers the PullRequest listing 500 for 300 s, starting 1200 s after its stamp; the fake served 500s AND Ready
#        went Unknown. If either did not happen this is an INSTRUMENT FAILURE, never a pass.
#   E4b  the PullRequest stamp is unchanged across it.   E4c  its report still arrives at stamp + 3600 s, not an hour after the Unknown.
#   E5a  after the report the fake switches repo refuse-dk to accept (201): Ready=True within 900 s.   E5b  metadata.generation constant
#        (no spec change). INFO: whether external-create-succeeded was written and whether the stamp remained.
#   C1a/b the control never gets the stamp and never reports, and did reach Ready=True (and the fake created its key).
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
# Takes about 70 minutes (67 on a GitHub runner). Exit 0 only if every expectation passes and no instrument failed. Output ends with a RESULT line.
set -uo pipefail
export LC_ALL=C
has(){ /usr/bin/grep "$@" >/dev/null; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VER="" context="" root="" OUT="${OASGEN_VALIDATE_OUT:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --context) context="${2:-}"; shift 2 ;;
    --root) root="${2:-}"; shift 2 ;;
    --out) OUT="${2:-}"; shift 2 ;;
    -*) echo "exit 2: unknown option $1" >&2; exit 2 ;;
    *) [ -z "$VER" ] || { echo "exit 2: unexpected argument $1" >&2; exit 2; }; VER="$1"; shift ;;
  esac
done
[ -n "$VER" ] || { echo "usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]" >&2; exit 2; }
root="${root:-$(cd "$here/../../.." && pwd)}"
case "$context" in
  kind-?*) ;;
  *) echo "exit 2: this harness installs oasgen-provider for real and needs --context kind-<name>, got '$context'; refusing" >&2; exit 2 ;;
esac
[ -f "$root/chart/Chart.yaml" ] || { echo "exit 2: $root/chart/Chart.yaml not found (--root must be the repository root)" >&2; exit 2; }
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/crp}"
mkdir -p "$OUT"
CTX="$context"; NS=krateo-system
CRD_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider-crds"
OASGEN_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider"
# python:3.12-alpine, multi-arch index digest; the fake only needs the stdlib
FAKE_IMAGE="docker.io/library/python:3.12-alpine@sha256:c5ba3deef00c7758561a0f03c26f44f10589263d40e732b8748e0d1f38f6dd89"
ifail(){ echo "  INSTRUMENT FAILED: $*"; echo "$*" >> "$OUT/instrument-failed.txt"; }
K=(kubectl --context "$CTX" --request-timeout=60s)
H=(helm --kube-context "$CTX")
FAKEURL=http://fake.krateo-system.svc.cluster.local:8080
ANN=krateo.io/create-refused-since
ts(){ date -u +%FT%TZ; }
now(){ date -u +%s.%N; }
W=
rm -f "$OUT/instrument-failed.txt" "$OUT/samples.tsv" "$OUT/schedule.tsv"; : > "$OUT/samples.tsv"; : > "$OUT/schedule.tsv"

[ -f "$here/fake.py" ] && [ -f "$here/analyze.py" ] || { echo "REFUSE: fake.py or analyze.py missing in $here"; exit 2; }
if "${K[@]}" get crd restdefinitions.ogen.krateo.io >/dev/null 2>&1; then
  echo "exit 2: restdefinitions.ogen.krateo.io already exists in $CTX; this harness needs a kind cluster without oasgen-provider" >&2; exit 2
fi
cleanup(){ echo "[$(ts)] cleanup"; [ -n "$W" ] && rm -rf "${W:?}"; }
trap cleanup EXIT; trap 'echo interrupted; exit 130' INT TERM
W=$(mktemp -d)
cp -R "$root/chart" "$W/c"; sed -i.bak 's/CHART_VERSION/0.0.0-probe/g;s/APP_VERSION/0.0.0-probe/g' "$W/c/Chart.yaml"; rm -f "$W/c/Chart.yaml.bak"
echo "chart $(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo unknown); oasgen $VER; out $OUT"

# ---- cluster, oasgen, fake vendor
"${K[@]}" create ns $NS >/dev/null || exit 4
"${H[@]}" install oasgen-provider-crds "$CRD_CHART" --version "$VER" -n $NS --wait --timeout 10m >/dev/null || exit 4
"${H[@]}" install oasgen-provider "$OASGEN_CHART" --version "$VER" -n $NS --wait --timeout 15m >/dev/null || exit 4
"${K[@]}" -n $NS create configmap fake-py --from-file=fake.py="$here/fake.py" >/dev/null || exit 4
"${K[@]}" apply -f - >/dev/null <<YAML || exit 4
apiVersion: apps/v1
kind: Deployment
metadata: {name: fake, namespace: $NS}
spec:
  replicas: 1
  selector: {matchLabels: {app: fake}}
  template:
    metadata: {labels: {app: fake}}
    spec:
      containers:
        - name: fake
          image: $FAKE_IMAGE
          command: ["python", "-u", "/app/fake.py"]
          ports: [{containerPort: 8080}]
          readinessProbe: {tcpSocket: {port: 8080}, periodSeconds: 2}
          volumeMounts: [{name: app, mountPath: /app}]
      volumes: [{name: app, configMap: {name: fake-py}}]
---
apiVersion: v1
kind: Service
metadata: {name: fake, namespace: $NS}
spec:
  selector: {app: fake}
  ports: [{port: 8080, targetPort: 8080}]
YAML
"${K[@]}" -n $NS wait --for=condition=Available deploy/fake --timeout=5m >/dev/null || { echo "fake not Available"; "${K[@]}" -n $NS describe pod -l app=fake | tail -30; exit 4; }
echo "[$(ts)] fake up"
# the admin endpoint is the only way the harness steers the fake; it is reached by kubectl exec inside the runner's cluster
fx(){ "${K[@]}" -n $NS exec deploy/fake -- wget -q -T 5 -O - "$1"; }
# admin <query>: apply a switch and prove the fake reports the state back
admin(){ local r; r=$(fx "http://127.0.0.1:8080/__admin?$1") || { ifail "admin call '$1' failed"; return 1; }
  echo "[$(ts)] admin $1 -> $r"; printf '%s' "$r" | has '"repo"' || { ifail "admin call '$1' answered '$r'"; return 1; }; }
fx "http://127.0.0.1:8080/_marker/probe" >/dev/null || { echo "marker probe failed"; exit 4; }
"${K[@]}" -n $NS logs deploy/fake --tail=-1 | has -F ' /_marker/probe 200' || { echo "marker probe not in the fake log"; exit 4; }
# instrument check: the fake really refuses and really accepts, by repo name, before any controller is involved
c1=$(fx "http://127.0.0.1:8080/__admin?repo=refuse-selftest") && printf '%s' "$c1" | has '"mode": "refuse"' || { echo "fake self-check: a refuse- repo is not in mode refuse ($c1)"; exit 4; }
c2=$(fx "http://127.0.0.1:8080/__admin?repo=ok-selftest") && printf '%s' "$c2" | has '"mode": "accept"' || { echo "fake self-check: an ok- repo is not in mode accept ($c2)"; exit 4; }
echo "  fake self-check: refuse-* refuses, other repos accept"

# ---- the chart, DeployKey and PullRequest, against the fake
"${H[@]}" install github-provider-kog "$W/c" -n $NS --set 'kinds={DeployKey,PullRequest}' --set githubBaseUrl=$FAKEURL --wait --timeout 10m >/dev/null || { echo "helm install of the chart failed"; exit 4; }
for rd in github-provider-kog-deploykey github-provider-kog-pullrequest; do
  s=; for i in $(seq 1 45); do s=$("${K[@]}" -n $NS get restdefinition $rd -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null); [ "$s" = True ] && break; sleep 20; done
  echo "[$(ts)] RD $rd Ready=$s"
  [ "$s" = True ] || { "${K[@]}" -n $NS get restdefinition $rd -o json | jq '.status.conditions'; exit 4; }
  "${K[@]}" -n $NS rollout status deploy/$rd-controller --timeout=5m >/dev/null || { echo "controller rollout failed: $rd"; exit 4; }
done
"${K[@]}" -n $NS create secret generic gh-token --from-literal=token=dummy-not-a-credential >/dev/null || exit 4
for k in DeployKey PullRequest; do printf 'apiVersion: github.krateo.io/v1alpha1\nkind: %sConfiguration\nmetadata: {name: cfg, namespace: %s}\nspec: {authentication: {bearer: {tokenRef: {name: gh-token, namespace: %s, key: token}}}}\n---\n' $k $NS $NS; done | "${K[@]}" apply -f - >/dev/null || exit 4
# a controller that cannot read the token Secret would put its own reason on the CR first: wait until both can
for k in deploykey pullrequest; do
  sa=$("${K[@]}" -n $NS get deploy github-provider-kog-$k-controller -o jsonpath='{.spec.template.spec.serviceAccountName}'); okc=
  for i in $(seq 1 60); do [ "$("${K[@]}" auth can-i get secret/gh-token -n $NS --as=system:serviceaccount:$NS:$sa 2>/dev/null)" = yes ] && { okc=1; break; }; sleep 5; done
  [ -n "$okc" ] || { echo "STOP: $k SA never gained read on gh-token"; exit 7; }; done
VD=$("${K[@]}" get crd deploykeys.github.krateo.io -o jsonpath='{.spec.versions[0].name}'); VP=$("${K[@]}" get crd pullrequests.github.krateo.io -o jsonpath='{.spec.versions[0].name}')
{ [ -n "$VD" ] && [ -n "$VP" ]; } || { echo "STOP: a CRD is missing"; exit 7; }
echo "[$(ts)] controllers can read the token Secret; CRD versions DeployKey $VD PullRequest $VP; oasgen controller image $("${K[@]}" -n $NS get deploy github-provider-kog-deploykey-controller -o jsonpath='{.spec.template.spec.containers[0].image}')"

# ---- sampling
DKR=deploykeys.github.krateo.io; PRR=pullrequests.github.krateo.io
JQS='([.status.conditions[]?|select(.type=="Ready")][0]) as $c | [(.metadata.generation|tostring), ($c.status // "none"), ($c.reason // "-"), ($c.lastTransitionTime // "-"), (.metadata.annotations["'$ANN'"] // "-"), (.metadata.annotations["krateo.io/external-create-succeeded"] // "-")] | @tsv'
DK_CRP=0; PR_CRP=0; LAST=""
# sample <cr> <resource>: one TSV line; a failed read is recorded as ERR (counted by analyze.py), never skipped
sample(){ local t o line; t=$(now)
  if o=$("${K[@]}" -n $NS get "$2" "$1" -o json 2>"$OUT/.err"); then
    if line=$(printf '%s' "$o" | jq -r "$JQS" 2>"$OUT/.err"); then
      printf '%s\t%s\t%s\n' "$t" "$1" "$line" >> "$OUT/samples.tsv"; LAST=$line
      case "$line" in *CreateRefusedPersistently*) [ "$1" = dk-refuse ] && DK_CRP=1; [ "$1" = pr-refuse ] && PR_CRP=1 ;; esac
      return 0; fi; fi
  printf '%s\t%s\tERR\n' "$t" "$1" >> "$OUT/samples.tsv"; echo "[$(ts)] read error $1: $(head -c 200 "$OUT/.err")"; return 1; }
annep(){ date -u -d "$1" +%s 2>/dev/null; }
# stamp <cr>: the annotation value of the last sample of that CR, or empty
lastann(){ awk -F'\t' -v c="$1" '$2==c && NF==8 {a=$7} END{ if (a!="" && a!="-") print a }' "$OUT/samples.tsv"; }

echo "[$(ts)] ===== start: three CRs ====="
"${K[@]}" -n $NS exec deploy/fake -- wget -q -T 5 -O /dev/null "http://127.0.0.1:8080/_marker/start" || ifail "start marker not delivered"
"${K[@]}" apply -f - >/dev/null <<YAML || exit 4
apiVersion: github.krateo.io/$VD
kind: DeployKey
metadata: {name: dk-refuse, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: fakeorg, repo: refuse-dk, title: crp-refuse, key: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKogTestKeyNotReal kog@example", read_only: true}
---
apiVersion: github.krateo.io/$VD
kind: DeployKey
metadata: {name: dk-ok, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: fakeorg, repo: ok-dk, title: crp-ok, key: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKogTestKeyNotReal kog@example", read_only: true}
---
apiVersion: github.krateo.io/$VP
kind: PullRequest
metadata: {name: pr-refuse, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: fakeorg, repo: refuse-pr, head: crp-head, base: main, title: crp-title, body: throwaway}
YAML
T0=$(date -u +%s); DEADLINE=$((T0 + 6300)); OUTAGE_STATE=0; OUTAGE_AT=; NEXTLOG=$((T0 + 300))
echo "[$(ts)] loop until both refused CRs report CreateRefusedPersistently (deadline +6300 s)"
while [ "$(date -u +%s)" -lt "$DEADLINE" ]; do
  sample dk-refuse $DKR; sample pr-refuse $PRR; sample dk-ok $DKR
  n=$(date -u +%s)
  # E4: 1200 s after the PullRequest stamp the listing goes down for 300 s (by the stamp's own clock, not by the sampler's)
  pa=$(lastann pr-refuse)
  if [ "$OUTAGE_STATE" = 0 ] && [ -n "$pa" ]; then pe=$(annep "$pa") || pe=
    if [ -z "$pe" ]; then ifail "cannot parse the PullRequest stamp '$pa'"; OUTAGE_STATE=9
    elif [ "$n" -ge $((pe + 1200)) ]; then admin "repo=refuse-pr&list500=1" && { echo "outage_start $(now)" >> "$OUT/schedule.tsv"; OUTAGE_AT=$n; OUTAGE_STATE=1; } || OUTAGE_STATE=9; fi
  elif [ "$OUTAGE_STATE" = 1 ] && [ "$n" -ge $((OUTAGE_AT + 300)) ]; then
    admin "repo=refuse-pr&list500=0" && { echo "outage_end $(now)" >> "$OUT/schedule.tsv"; OUTAGE_STATE=2; } || OUTAGE_STATE=9; fi
  [ "$n" -ge "$NEXTLOG" ] && { NEXTLOG=$((n + 300)); echo "[$(ts)] +$((n - T0)) s dk-refuse=$(awk -F'\t' '$2=="dk-refuse" && NF==8 {l=$4"/"$5" ann="$7} END{print l}' "$OUT/samples.tsv") pr-refuse=$(awk -F'\t' '$2=="pr-refuse" && NF==8 {l=$4"/"$5" ann="$7} END{print l}' "$OUT/samples.tsv") dk-ok=$(awk -F'\t' '$2=="dk-ok" && NF==8 {l=$4"/"$5" ann="$7} END{print l}' "$OUT/samples.tsv") outage_state=$OUTAGE_STATE"; }
  [ "$DK_CRP" = 1 ] && [ "$PR_CRP" = 1 ] && break
  sleep 10
done
[ "$OUTAGE_STATE" = 2 ] || { [ "$OUTAGE_STATE" = 1 ] && admin "repo=refuse-pr&list500=0" && echo "outage_end $(now)" >> "$OUT/schedule.tsv"; }
echo "[$(ts)] loop ended: dk-refuse reported=$DK_CRP pr-refuse reported=$PR_CRP"

# ---- E5: the vendor starts accepting the create; no spec change
if [ "$DK_CRP" = 1 ]; then
  admin "repo=refuse-dk&mode=accept" && echo "switch_accept $(now)" >> "$OUT/schedule.tsv"
  SW=$(date -u +%s); done_at=
  while [ "$(date -u +%s)" -lt $((SW + 900)) ]; do
    sample dk-refuse $DKR; sample pr-refuse $PRR; sample dk-ok $DKR
    case "$(awk -F'\t' '$2=="dk-refuse" && NF==8 {s=$4} END{print s}' "$OUT/samples.tsv")" in True) [ -n "$done_at" ] || done_at=$(date -u +%s) ;; esac
    [ -n "$done_at" ] && [ "$(date -u +%s)" -ge $((done_at + 120)) ] && break
    sleep 10
  done
  echo "[$(ts)] E5 phase ended (Ready=True first seen after $([ -n "$done_at" ] && echo $((done_at - SW)) || echo never) s)"
else
  echo "[$(ts)] dk-refuse never reported: E5 is not run (E3 fails)"
fi

# ---- captures and verdict
"${K[@]}" -n $NS exec deploy/fake -- wget -q -T 5 -O /dev/null "http://127.0.0.1:8080/_marker/run-end" || ifail "end marker not delivered"
"${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake.log" 2>&1; [ -s "$OUT/fake.log" ] || ifail "fake log empty"
for k in deploykey pullrequest; do "${K[@]}" -n $NS logs deploy/github-provider-kog-$k-controller --tail=-1 --timestamps > "$OUT/rdc-$k.log" 2>&1; done
"${K[@]}" -n $NS get events -o json > "$OUT/events.json" 2>"$OUT/events.err" || ifail "events not captured"
for c in "$DKR dk-refuse" "$DKR dk-ok" "$PRR pr-refuse"; do set -- $c; "${K[@]}" -n $NS get $1 $2 -o yaml > "$OUT/cr-$2.yaml" 2>>"$OUT/cr.err" || ifail "CR $2 not captured"; done
echo "outputs in $OUT"
echo; echo "---- analysis"
python3 -I "$here/analyze.py" "$OUT" | tee "$OUT/analysis.txt"; arc=${PIPESTATUS[0]}
nins=$(/usr/bin/grep -c '' "$OUT/instrument-failed.txt" 2>/dev/null || true); nins=${nins:-0}
if [ "$arc" = 0 ] && [ "$nins" = 0 ]; then echo "RESULT: $(/usr/bin/grep -c '  EXPECT .*: PASS$' "$OUT/analysis.txt")/$(/usr/bin/grep -c '  EXPECT ' "$OUT/analysis.txt") expectations pass"; exit 0; fi
echo "RESULT: $(/usr/bin/grep -c '  EXPECT .*: PASS$' "$OUT/analysis.txt" || true)/$(/usr/bin/grep -c '  EXPECT ' "$OUT/analysis.txt" || true) expectations pass (SOME FAILED, see above; harness instrument failures=$nins, analysis rc=$arc)"; exit 1

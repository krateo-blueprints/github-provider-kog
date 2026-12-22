#!/usr/bin/env bash
# f901: a create that gets NO HTTP status (transport error) on a findby kind (PullRequest), oasgen-provider
# krateo-platformops/oasgen-provider#901 and the behaviour built on it (#967, #140, #1044).
# A kind cluster (the caller's) + a FAKE GitHub (fake.py, run as a pod). No real GitHub, no real credential: the Secret
# holds the literal dummy-not-a-credential.
#
# oasgen classifies a create with status code 0 as "outcome unknown": krateo.io/external-create-pending stays newest,
# Ready=False/CreateOutcomeUnknown, and later passes run an existence check. Two arms, same kind (PullRequest):
#   f901-nocommit  the fake drops the POST and stores nothing. After the fake turns healthy the listing has no match, so the
#                  CR must stay stuck; it escalates (CreateOutcomeUnknown -> CreateOutcomeUnresolved) once the pending
#                  marker is older than 15 min, and exactly one escalation log line and one Warning event are emitted.
#   f901-commit    the fake stores the PR and drops the response. After the switch the listing contains it, so the CR adopts it.
# PullRequest declares no delete verb, so from oasgen 1.8.0 (VerbDeclarer, #1044) a delete is released at once with one
# Warning DeleteNotDeclared, before any create-outcome wait; both CRs must delete. Older versions (not run by the workflow)
# held the nocommit delete blocked behind DeletionWaitsOnCreateOutcome; newdel() below selects the expectation by version.
# Checked, as EXPECT lines (10 on oasgen >= 1.8.0): the Ready sequence, the escalation log lines and Warning events (one per
# reason, count 1, <= 1024 bytes, no '[truncated'), DeleteNotDeclared events and the delete outcomes. #967 is asserted
# separately: the stuck CR carries a CannotInitializeManagedResource event describing its state.
#
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
# Exit 0 only if every expectation passes. Output ends with a RESULT line.
set -uo pipefail
export LC_ALL=C
has(){ /usr/bin/grep "$@" >/dev/null; }   # capture-free grep -q that cannot SIGPIPE its producer under pipefail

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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/f901}"
mkdir -p "$OUT"
CTX="$context"; NS=krateo-system
CRD_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider-crds"
OASGEN_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider"
# python:3.12-alpine, multi-arch index digest; the fake only needs the stdlib
FAKE_IMAGE="docker.io/library/python:3.12-alpine@sha256:c5ba3deef00c7758561a0f03c26f44f10589263d40e732b8748e0d1f38f6dd89"
# a failed instrument is recorded as well as printed, so the final verdict cannot miss it
ifail(){ echo "$*"; echo "$*" >> "$OUT/instrument-failed.txt"; }

# newdel VER: true for 1.8.0-rc.N (N>=1) and plain X.Y.Z >= 1.8.0 (delete released by #1044 for a kind with no delete verb)
newdel(){ local v=$1
  if [[ $v =~ ^1[.]8[.]0-rc[.]([0-9]+)$ ]]; then [ "${BASH_REMATCH[1]}" -ge 1 ]
  elif [[ $v =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]]; then [ "$(printf '%s\n1.8.0\n' "$v" | sort -V | head -1)" = 1.8.0 ]
  else return 1; fi; }
here_fake="$here/fake.py"
K=(kubectl --context "$CTX" --request-timeout=60s)
KD=(kubectl --context "$CTX")                 # no request timeout: used for the long delete wait
H=(helm --kube-context "$CTX")
RD=github-provider-kog-pullrequest; DEP=$RD-controller; PR=pullrequests.github.krateo.io
FAKEURL=http://fake.krateo-system.svc.cluster.local:8080
OWNER=fakeorg; REPO=fakerepo
ts(){ date -u +%FT%TZ; }
now(){ python3 -I -c 'import time; print("%.3f" % time.time())'; }
W=
rm -f "$OUT/expect.txt" "$OUT/instrument-failed.txt"

# ---- refusals before anything exists
[ -f "$here_fake" ] || { echo "REFUSE: $here_fake missing"; exit 2; }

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
# instrument check: every count below is cut by markers; a marker that never reaches the log would make
# every count read 0, so prove one lands before measuring anything.
"${K[@]}" -n $NS exec deploy/fake -- wget -q -O /dev/null "http://127.0.0.1:8080/_marker/probe" || { echo "marker probe failed (wget missing?)"; exit 4; }
"${K[@]}" -n $NS logs deploy/fake --tail=-1 | has -F ' /_marker/probe 200 ' || { echo "marker probe not in the fake log"; exit 4; }
echo "  marker probe present in the fake log"

# ---- chart against the fake; the RD must accept an http serverURL (visible, not silent)
"${H[@]}" install github-provider-kog "$W/c" -n $NS --set 'kinds={PullRequest}' --set githubBaseUrl=$FAKEURL --wait --timeout 10m >/dev/null || { echo "helm install of the chart failed"; exit 4; }
s=
for i in $(seq 1 45); do s=$("${K[@]}" -n $NS get restdefinition $RD -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null); [ "$s" = True ] && break; sleep 20; done
echo "[$(ts)] RD Ready=$s"
if [ "$s" != True ]; then echo "RD NOT READY (does oasgen accept an http serverURL?). Full conditions:"
  "${K[@]}" -n $NS get restdefinition $RD -o json | jq '.status.conditions'; exit 4; fi
"${K[@]}" -n $NS rollout status deploy/$DEP --timeout=5m >/dev/null || { echo "controller rollout failed"; exit 4; }
V=$("${K[@]}" get crd $PR -o jsonpath='{.spec.versions[0].name}'); echo "  CR version $V; controller image $("${K[@]}" -n $NS get deploy $DEP -o jsonpath='{.spec.template.spec.containers[0].image}')"
"${K[@]}" -n $NS create secret generic gh-token --from-literal=token=dummy-not-a-credential >/dev/null || exit 4
"${K[@]}" apply -f - >/dev/null <<YAML || exit 4
apiVersion: github.krateo.io/v1alpha1
kind: PullRequestConfiguration
metadata: {name: cfg, namespace: $NS}
spec: {authentication: {bearer: {tokenRef: {name: gh-token, namespace: $NS, key: token}}}}
YAML

# ---- helpers
fakeexec(){ "${K[@]}" -n $NS exec deploy/fake -- "$@"; }
mode(){ fakeexec sh -c "echo $1 > /tmp/mode; echo \"[$(ts)] fake mode now: \$(cat /tmp/mode)\""; }
# a marker that does not land means the fake is unresponsive, which voids every count after it: say so loudly
# (an earlier fake deadlocked silently and voided half a run).
marker(){ fakeexec wget -q -T 5 -O /dev/null "http://127.0.0.1:8080/_marker/$1" 2>/dev/null || echo "[$(ts)] !!! FAKE UNRESPONSIVE at marker $1: counts and states after this point are NOT valid"; }
fakelog(){ "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake-$1.log" 2>&1; "${K[@]}" -n $NS logs deploy/fake --tail=-1 --timestamps > "$OUT/fake-ts-$1.log" 2>&1; }
rdclog(){ "${K[@]}" -n $NS logs deploy/$DEP --tail=-1 --timestamps > "$OUT/rdc-$1.log" 2>&1; }
# snap <cr>: one line with Ready, Synced (message cut to 200), status.number and every krateo.io/* annotation. Also
# records, per CR, the first time Ready reason was CreateOutcomeUnknown / CreateOutcomeUnresolved /
# DeletionWaitsOnCreateOutcome (cou-/cour-/dwc-), the Ready sequence (readyseq-) and the last Ready/Synced state.
snap(){ local cr=$1 j rr sy
  j=$("${K[@]}" -n $NS get $PR "$cr" -o json 2>/dev/null) || { echo "[$(ts)] $cr: get failed"; return; }
  echo "$j" | jq -r --arg t "$(ts)" --arg cr "$cr" '
    def c($k): ([.status.conditions[]?|select(.type==$k)][0]) as $c
      | if $c then "\($c.status)/\($c.reason // "-") \"\((($c.message // "")|gsub("\n";" "))[0:200])\"" else "none" end;
    "[\($t)] \($cr): Ready=\(c("Ready")) Synced=\(c("Synced")) number=\(.status.number // "-") ann=\((.metadata.annotations // {}) | with_entries(select(.key|startswith("krateo.io/"))) | tojson)"'
  rr=$(echo "$j" | jq -r '[.status.conditions[]?|select(.type=="Ready")][0] | "\(.status)/\(.reason)"')
  sy=$(echo "$j" | jq -r '[.status.conditions[]?|select(.type=="Synced")][0] | "\(.status)/\(.reason)"')
  echo "$rr" > "$OUT/lastready-$cr"; echo "$sy" > "$OUT/lastsynced-$cr"
  case "$rr" in */CreateOutcomeUnknown) [ -f "$OUT/cou-$cr" ] || now > "$OUT/cou-$cr";;
    */CreateOutcomeUnresolved) [ -f "$OUT/cour-$cr" ] || now > "$OUT/cour-$cr";;
    */DeletionWaitsOnCreateOutcome) [ -f "$OUT/dwc-$cr" ] || now > "$OUT/dwc-$cr";; esac
  # Ready sequence: append only when it differs from the last line (a non-empty state only)
  [ -z "$rr" ] || [ "$(tail -n 1 "$OUT/readyseq-$cr" 2>/dev/null)" = "$rr" ] || echo "$rr" >> "$OUT/readyseq-$cr"; }
# snaps <cr> <total seconds> <interval> [other-cr]: snap on the interval; other-cr every 4th tick
snaps(){ local cr=$1 tot=$2 iv=$3 other=${4:-} end n=0; end=$(python3 -I -c 'import sys,time; print(time.time()+float(sys.argv[1]))' "$tot")
  while python3 -I -c 'import sys,time; sys.exit(0 if time.time()<float(sys.argv[1]) else 1)' "$end"; do
    snap "$cr"; n=$((n+1)); [ -n "$other" ] && [ $((n % 4)) = 0 ] && snap "$other"; sleep "$iv"; done; }
applycr(){ local cr=$1 head=$2 title=$3
  "${K[@]}" apply -f - >/dev/null <<YAML
apiVersion: github.krateo.io/$V
kind: PullRequest
metadata: {name: $cr, namespace: $NS, annotations: {krateo.io/connector-verbose: "true"}}
spec: {configurationRef: {name: cfg}, owner: $OWNER, repo: $REPO, head: "$head", base: main, title: "$title", body: throwaway}
YAML
}
# counts <fakelog> <startmarker> <endmarker|END>: per head POSTs by status, listing GETs, GET-by-number, in that segment
counts(){ awk -v a="$2" -v b="$3" '
  $3 ~ /^\/_marker\// { m=substr($3,10); if (m==a) on=1; else if (m==b) on=0; next }
  on && $2=="POST" { h="?"; for(i=6;i<=NF;i++) if ($i ~ /^head=/) h=substr($i,6); p[h" -> "$4]++ }
  on && $2=="GET" && $3 ~ /\/pulls(\?|$)/ { lg++ }
  on && $2=="GET" && $3 ~ /\/pulls\/[0-9]+/ { ng++ }
  on && $2=="PATCH" { pa++ }
  END { for (k in p) printf "    POST head %s: %d\n", k, p[k]; if (!length(p)) print "    POST: 0";
        printf "    listing GETs (not attributable to one CR: every CR lists the same repo): %d\n    GET by number: %d\n    PATCH: %d\n", lg, ng, pa }' "$1"; }

# ---- one arm
# arm <cr> <head> <title> <dropmode> <tag> <other-cr or "">
arm(){ local cr=$1 head=$2 title=$3 dm=$4 tag=$5 other=${6:-} t0
  echo; echo "[$(ts)] ===== ARM $tag: mode $dm, CR $cr (head $head) ====="
  mode "$dm"; marker "$tag-start"; t0=$(now); echo "$t0" > "$OUT/apply-$cr"
  applycr "$cr" "$head" "$title"
  echo "[$(ts)] --- $tag phase 1: snap every 15 s for 6 min"
  snaps "$cr" 360 15 "$other"
  cp "$OUT/lastready-$cr" "$OUT/switchready-$cr"; cp "$OUT/lastsynced-$cr" "$OUT/switchsynced-$cr"
  echo "[$(ts)] --- $tag switch to healthy"
  mode healthy; marker "$tag-healthy"
  echo "[$(ts)] --- $tag phase 2: snap every 30 s for 10 min"
  snaps "$cr" 600 30 "$other"
  snap "$cr"; marker "$tag-end"
  fakelog "$tag"; rdclog "$tag"
  echo "[$(ts)] $tag counts, phase 1 (before the switch):"; counts "$OUT/fake-$tag.log" "$tag-start" "$tag-healthy"
  echo "[$(ts)] $tag counts, phase 2 (after the switch):"; counts "$OUT/fake-$tag.log" "$tag-healthy" "$tag-end"
  echo "  status.number: $("${K[@]}" -n $NS get $PR "$cr" -o jsonpath='{.status.number}')"
  echo "  logs saved: $OUT/fake-$tag.log fake-ts-$tag.log rdc-$tag.log"; }

arm f901-nocommit f901/a f901-a drop-nocommit f901-nocommit ""
arm f901-commit   f901/b f901-b drop-commit   f901-commit   f901-nocommit

marker run-end; fakelog all; rdclog all

# ---- #967 after-arm: does the STUCK CR now carry an event that describes its state? Asserted on PRESENCE of
# the reason AND a message starting "cannot determine creation result" (the :887 site, 461-char prefix), NOT on
# the count: #972 adds its own events on the update path. A much shorter message under the same reason is the
# :866 site (330-char prefix), not a truncation. On oasgen 1.0.0 the stuck CR carried no event describing its state.
echo; echo "[$(ts)] ===== events on the stuck CR f901-nocommit (#967) ====="
"${K[@]}" -n $NS get events --field-selector involvedObject.name=f901-nocommit -o json > "$OUT/events-f901-nocommit.json"
jq -r '"  core/v1 Event objects: \(.items|length)", (.items[] | "    \(.type) \(.reason) x\(.count // 1) len=\(.message|length) \(.message|.[0:110])")' "$OUT/events-f901-nocommit.json"
n967=$(jq '[.items[] | select(.reason=="CannotInitializeManagedResource" and (.message|startswith("cannot determine creation result")))] | length' "$OUT/events-f901-nocommit.json")
A967=0
if [ "${n967:-0}" -gt 0 ]; then A967=1; echo "  #967 ASSERTION: a CannotInitializeManagedResource event describing the stuck state is PRESENT ($n967): HOLDS"
else echo "  #967 ASSERTION: no CannotInitializeManagedResource event starting 'cannot determine creation result': FAILS"; fi
# Three runtime constants share the reason: errCreateIncomplete (461-char prefix, the unmarked path this arm is
# expected to take), errCreateUnanswerable (330, also starts "cannot determine creation result"), and
# errCreatePendingUndetermined ("a create is pending: ...", the transient-MARKED path). The last is a finding to
# report, not a failed assertion. Length is checked as a BOUND (< 1024, what the API accepts), not an equality.
echo "  events whose message starts 'a create is pending:' (the marked path): $(jq '[.items[] | select(.message|startswith("a create is pending:"))] | length' "$OUT/events-f901-nocommit.json")"
jq -r '[.items[] | select(.reason=="CannotInitializeManagedResource") | .message|utf8bytelength] | if length==0 then "  CannotInitializeManagedResource UTF-8 byte lengths: none" else "  CannotInitializeManagedResource UTF-8 byte lengths: \(.) ; all < 1024 bytes (the events.k8s.io/v1 limit): \(all(. < 1024))" end' "$OUT/events-f901-nocommit.json"
echo "  'Server rejected event' lines in the controller log: $(grep -c 'Server rejected event' "$OUT/rdc-all.log")"
# oasgen >= 1.2.0 (runtime v1.36.0) clamps every event message to 1024 bytes, appending " … [truncated N bytes]"
# and logging the full text once at Warn. A clamped message passes the "< 1024" check above, so it must be told apart.
# SCOPE: from oasgen 1.4.0 BOTH paths are clamped, with the same '[truncated' marker: runtime events (Controller.
# recordEvent, worker.go:2217 in v1.38.1) and RDC handler events (go/rest-dynamic-controller/internal/controllers/
# event_clamp.go:96, #1005). Before 1.4.0 handler events (h.eventRecorder.Event -> plumbing APIRecorder) were unclamped
# (a 400 and a lost event), so on older versions a zero here does not cover them. The two Warn texts differ (TRW, TRH).
echo "  events whose message carries the runtime's truncation suffix '[truncated': $(jq '[.items[] | select(.message|test("\\[truncated [0-9]+ bytes\\]"))] | length' "$OUT/events-f901-nocommit.json") (must be 0 for a fit-by-design PASS)"
# runtime v1.36.0 worker.go:2128 (v1.38.1 worker.go:2217, same literal) logs the full text once at Warn per clamped event.
TRW="Event message exceeds the apiserver's limit and was truncated; the full text is in this log line"
echo "  controller Warn lines for a clamped event: $(grep -cF "$TRW" "$OUT/rdc-all.log") (0 for a fit-by-design PASS; when nonzero it is per call, so it can exceed the marker count of aggregated events)"
grep -F "$TRW" "$OUT/rdc-all.log" | grep -o '"reason":"[^"]*"' | sort | uniq -c | sed 's/^/    by reason: /'
# oasgen >= 1.4.0 handler-event clamp (event_clamp.go:96); the log line carries "object" and "reason" keys.
TRH="Event note exceeds the apiserver's 1024-byte limit and was truncated; the full text is in this log line"
echo "  controller Warn lines for a clamped HANDLER event (oasgen >= 1.4.0): $(grep -cF "$TRH" "$OUT/rdc-all.log") (0 for a fit-by-design PASS)"
grep -F "$TRH" "$OUT/rdc-all.log" | grep -o '"reason":"[^"]*"' | sort | uniq -c | sed 's/^/    by reason: /'
grep -F "$TRH" "$OUT/rdc-all.log" | grep -o '"object":"[^"]*"' | sort | uniq -c | sed 's/^/    by object: /'
echo; echo "== POSTs per head ref over the whole run (fake log)"
awk '$2=="POST" { h="?"; for(i=6;i<=NF;i++) if ($i ~ /^head=/) h=substr($i,6); c[h" -> "$4]++ } END { for (k in c) printf "  %s: %d\n", k, c[k] }' "$OUT/fake-all.log" | sort
echo "== requests by auth header presence (fake never logs values; auth=yes/no counts)"
awk '{ for(i=1;i<=NF;i++) if ($i ~ /^auth=/) a[$i]++ } END { for (k in a) printf "  %s: %d\n", k, a[k] }' "$OUT/fake-all.log"

# ---- DELETE probe (no finalizer or annotation is touched by this script)
echo; echo "[$(ts)] ===== final markers before the delete probe ====="
for cr in f901-nocommit f901-commit; do snap "$cr"; done
echo; echo "[$(ts)] ===== DELETE probe ====="
# Non-blocking delete (nothing else observes the CR during a blocking --wait): issue it with --wait=false, then poll
# every 10 s for up to 300 s, snapping each time. A get error that is not NotFound is logged and does NOT count as gone.
for cr in f901-nocommit f901-commit; do
  d0=$(now); echo "$d0" > "$OUT/delstart-$cr"; echo "[$(ts)] delete $cr (--wait=false, poll every 10 s up to 300 s)"
  "${KD[@]}" -n $NS delete $PR "$cr" --wait=false || echo "  [$(ts)] delete command exited non-zero for $cr"
  dr="TIMED OUT or failed"
  for i in $(seq 0 30); do
    ge=$("${K[@]}" -n $NS get $PR "$cr" -o name 2>&1); grc=$?
    if [ $grc != 0 ] && printf '%s' "$ge" | has NotFound; then dr=returned; break; fi
    [ $grc = 0 ] || echo "  [$(ts)] $cr get error (not counted as gone): $(printf '%s' "$ge" | head -c 200)"
    [ $i = 30 ] && break
    [ $grc != 0 ] || snap "$cr"
    sleep 10; done
  d1=$(now); echo "$dr" > "$OUT/delres-$cr"; python3 -I -c 'import sys; print("%.1f" % (float(sys.argv[2])-float(sys.argv[1])))' "$d0" "$d1" > "$OUT/deldur-$cr"
  echo "[$(ts)] $cr delete: $dr after $(cat "$OUT/deldur-$cr") s"
  if [ "$dr" != returned ]; then "${K[@]}" -n $NS get $PR "$cr" -o jsonpath='{.metadata.finalizers}' > "$OUT/finalizers-$cr" 2>&1
    echo "  finalizers: $(cat "$OUT/finalizers-$cr")"
    echo "  annotations: $("${K[@]}" -n $NS get $PR "$cr" -o json 2>&1 | jq -c '.metadata.annotations // {}')"
    snap "$cr"; fi; done
marker delete-end
fakelog final; rdclog final
# events after the delete probe (the escalation events are emitted during it); events outlive the CR, so the commit CR being gone is fine
for cr in f901-nocommit f901-commit; do
  "${K[@]}" -n $NS get events --field-selector involvedObject.name=$cr -o json > "$OUT/events-$cr-final.json" 2>"$OUT/events-$cr-final.err" || echo "  events fetch failed for $cr (see events-$cr-final.err)"; done

# ---- summary
echo; echo "================ SUMMARY (oasgen $VER) ================"
for cr in f901-nocommit f901-commit; do
  echo "--- $cr"
  if [ -f "$OUT/cou-$cr" ]; then python3 -I -c 'import sys; print("  time from apply to first CreateOutcomeUnknown: %.1f s" % (float(sys.argv[2])-float(sys.argv[1])))' "$(cat "$OUT/apply-$cr")" "$(cat "$OUT/cou-$cr")"
  else echo "  CreateOutcomeUnknown: never seen"; fi
  echo "  at the switch to healthy: Ready=$(cat "$OUT/switchready-$cr")  Synced=$(cat "$OUT/switchsynced-$cr")"
  echo "  at the end of the arm window (last snap): Ready=$(cat "$OUT/lastready-$cr")  Synced=$(cat "$OUT/lastsynced-$cr")"
  if [ "$(cat "$OUT/switchready-$cr")" = "$(cat "$OUT/lastready-$cr")" ] && [ "$(cat "$OUT/switchsynced-$cr")" = "$(cat "$OUT/lastsynced-$cr")" ]; then echo "  Ready/Synced changed after the switch: NO"; else echo "  Ready/Synced changed after the switch: YES"; fi
  echo "  POSTs by head/status, whole run: $(awk -v h="head=$(case $cr in f901-nocommit) echo f901/a;; *) echo f901/b;; esac)" '$2=="POST" { for(i=6;i<=NF;i++) if ($i==h) c[$4]++ } END { for (k in c) printf "%s x%d  ", k, c[k]; if (!length(c)) printf "none" }' "$OUT/fake-final.log")"
  echo "  last snapshot with final markers (from the end of its arm, see above); delete: $(cat "$OUT/delres-$cr") after $(cat "$OUT/deldur-$cr") s"
done

# ---- #140 escalation (expected on runtime >= v1.37.0). Facts plus EXPECT lines; every instrument is checked before
# a zero is reported (an unreadable log or events file prints INSTRUMENT FAILED, never a count of 0).
esc140(){ local cr rl ev a b n seqs exp x reason pre
  echo; echo "---- #140 escalation (expected on runtime >= v1.37.0)"
  ex(){ echo "  EXPECT $1: $2"; echo "$1: $2" >> "$OUT/expect.txt"; }
  rl="$OUT/rdc-final.log"
  for cr in f901-nocommit f901-commit; do
    if [ -s "$OUT/readyseq-$cr" ]; then seqs=$(paste -sd'>' "$OUT/readyseq-$cr" | sed 's/>/ -> /g'); echo "  $cr Ready sequence: $seqs"
    else seqs=; ifail "  INSTRUMENT FAILED: $OUT/readyseq-$cr missing or empty"; fi
    if [ "$cr" = f901-nocommit ] && [ -n "$seqs" ]; then
      exp="False/CreateOutcomeUnknown -> False/CreateOutcomeUnresolved -> False/DeletionWaitsOnCreateOutcome"
      newdel "$VER" && exp="False/CreateOutcomeUnknown -> False/CreateOutcomeUnresolved"
      x=$(awk '/\/CreateOutcomeUnknown$/{on=1} on' "$OUT/readyseq-$cr" | paste -sd'>' - | sed 's/>/ -> /g')
      [ "$x" = "$exp" ] && ex "$cr sequence from the first CreateOutcomeUnknown is exactly '$exp'" PASS || ex "$cr sequence from the first CreateOutcomeUnknown is exactly '$exp' (got '$x')" FAIL
    fi
    for x in "cour:apply:first CreateOutcomeUnresolved:apply" "dwc:delstart:first DeletionWaitsOnCreateOutcome:delete start"; do
      a=${x%%:*}; x=${x#*:}; b=${x%%:*}; x=${x#*:}; reason=${x%%:*}; pre=${x#*:}
      if [ -f "$OUT/$a-$cr" ] && [ -f "$OUT/$b-$cr" ]; then python3 -I -c 'import sys; print("  %s: seconds from %s to %s: %.1f" % (sys.argv[1], sys.argv[4], sys.argv[5], float(sys.argv[3])-float(sys.argv[2])))' "$cr" "$(cat "$OUT/$b-$cr")" "$(cat "$OUT/$a-$cr")" "$pre" "$reason"
      else echo "  $cr: $reason never seen (after $pre)"; fi; done; done
  # controller log: lines are '<kubectl timestamp> {json}'; strip the prefix, tolerate non-JSON lines, match msg exactly
  esclines(){ sed 's/^[^{]*//' "$rl" | jq -R -r --arg m "$1" 'fromjson? | select(type=="object" and .msg==$m) | "\(.object // "?") reason=\(.reason // "?") pendingAge=\(.pendingAge // "?") bound=\(.bound // "?")"'; }
  esccount(){ sed 's/^[^{]*//' "$rl" | jq -R -r --arg m "$1" --arg o "$2" --arg r "${3:-}" 'fromjson? | select(type=="object" and .msg==$m and .object==$o and (if $r=="" then true else .reason==$r end)) | 1' | wc -l | tr -d ' '; }
  if [ ! -s "$rl" ]; then ifail "  INSTRUMENT FAILED: $rl is empty or missing"
  elif [ "$(sed 's/^[^{]*//' "$rl" | jq -R -r 'fromjson? | select(type=="object" and .msg=="Starting.") | 1' | wc -l | tr -d ' ')" = 0 ]; then ifail "  INSTRUMENT FAILED: no parseable JSON controller line (msg 'Starting.') in $rl"
  else
    for x in "create outcome escalated" "deletion waiting on create outcome"; do
      echo "  controller log lines with msg '$x' (object / reason / pendingAge / bound), any object:"
      esclines "$x" | sed 's/^/    /'; echo "    total: $(esclines "$x" | wc -l | tr -d ' ')"; done
    n=$(esccount "create outcome escalated" krateo-system/f901-nocommit CreateOutcomeUnresolved); [ "$n" = 1 ] && ex "exactly 1 'create outcome escalated' (reason CreateOutcomeUnresolved) for krateo-system/f901-nocommit" PASS || ex "exactly 1 'create outcome escalated' (reason CreateOutcomeUnresolved) for krateo-system/f901-nocommit (got $n)" FAIL
    if newdel "$VER"; then
      n=$(esccount "deletion waiting on create outcome" krateo-system/f901-nocommit); [ "$n" = 0 ] && ex "exactly 0 'deletion waiting on create outcome' log lines for krateo-system/f901-nocommit" PASS || ex "exactly 0 'deletion waiting on create outcome' log lines for krateo-system/f901-nocommit (got $n)" FAIL
    else
    n=$(esccount "deletion waiting on create outcome" krateo-system/f901-nocommit DeletionWaitsOnCreateOutcome); [ "$n" = 1 ] && ex "exactly 1 'deletion waiting on create outcome' (reason DeletionWaitsOnCreateOutcome) for krateo-system/f901-nocommit" PASS || ex "exactly 1 'deletion waiting on create outcome' (reason DeletionWaitsOnCreateOutcome) for krateo-system/f901-nocommit (got $n)" FAIL
    fi
    n=$(( $(esccount "create outcome escalated" krateo-system/f901-commit) + $(esccount "deletion waiting on create outcome" krateo-system/f901-commit) )); [ "$n" = 0 ] && ex "0 escalation log lines for krateo-system/f901-commit" PASS || ex "0 escalation log lines for krateo-system/f901-commit (got $n)" FAIL
  fi
  # events
  ev="$OUT/events-f901-nocommit-final.json"
  if ! jq -e '.items|type=="array"' "$ev" >/dev/null 2>&1; then ifail "  INSTRUMENT FAILED: $ev missing or not an events list"
  else
    for x in "CreateOutcomeUnresolved|the create outcome is unresolved: " "DeletionWaitsOnCreateOutcome|deletion is blocked: "; do
      if [ "${x%%|*}" = DeletionWaitsOnCreateOutcome ] && newdel "$VER"; then
        n=$(jq '[.items[]|select(.reason=="DeletionWaitsOnCreateOutcome")]|length' "$ev"); [ "$n" = 0 ] && ex "0 events DeletionWaitsOnCreateOutcome (delete released by #1044)" PASS || ex "0 events DeletionWaitsOnCreateOutcome (delete released by #1044) (got $n)" FAIL
        continue; fi
      reason=${x%%|*}; pre=${x#*|}
      echo "  events with reason $reason: $(jq --arg r "$reason" '[.items[]|select(.reason==$r)]|length' "$ev")"
      jq -r --arg r "$reason" '.items[]|select(.reason==$r)|"    type=\(.type) count=\(.count // "null") bytes=\(.message|utf8bytelength) first110=\(.message|.[0:110])"' "$ev"
      if jq -e --arg r "$reason" --arg p "$pre" '[.items[]|select(.reason==$r)] | length==1 and (.[0].type=="Warning") and ((.[0].count // 1)==1) and (.[0].message|utf8bytelength<=1024) and ((.[0].message|contains("[truncated"))|not) and (.[0].message|startswith($p))' "$ev" >/dev/null; then ex "$reason: exactly one Warning Event, count 1 or null, <= 1024 bytes, no '[truncated', prefix '$pre'" PASS
      else ex "$reason: exactly one Warning Event, count 1 or null, <= 1024 bytes, no '[truncated', prefix '$pre'" FAIL; fi; done
  fi
  if newdel "$VER"; then
    for cr in f901-nocommit f901-commit; do
      ev="$OUT/events-$cr-final.json"
      if ! jq -e '.items|type=="array"' "$ev" >/dev/null 2>&1; then ifail "  INSTRUMENT FAILED: $ev missing or not an events list"
      else n=$(jq '[.items[]|select(.reason=="DeleteNotDeclared" and .type=="Warning")]|length' "$ev"); c=$(jq '[.items[]|select(.reason=="DeleteNotDeclared" and .type=="Warning")|(.count // 1)]|add // 0' "$ev")
        [ "$n" = 1 ] && [ "$c" = 1 ] && ex "$cr exactly 1 Warning event DeleteNotDeclared (count 1)" PASS || ex "$cr exactly 1 Warning event DeleteNotDeclared (count 1) (got $n objects, count sum $c)" FAIL; fi; done
  fi
  # informational only (no EXPECT): events by reason per CR, and the reason new in 1.4.0 (#1010)
  for cr in f901-nocommit f901-commit; do
    ev="$OUT/events-$cr-final.json"
    if jq -e '.items|type=="array"' "$ev" >/dev/null 2>&1; then
      echo "  $cr events by reason (informational):"; jq -r '.items | group_by(.reason)[] | "    \(.[0].type) \(.[0].reason): \(length) object(s), sum of count \(map(.count // 1)|add)"' "$ev"
      echo "  $cr UnmodelledKeysReplayed events (new in 1.4.0, #1010; informational): $(jq '[.items[]|select(.reason=="UnmodelledKeysReplayed")]|length' "$ev")"
    else ifail "  INSTRUMENT FAILED: $ev missing or not an events list"; fi; done
  # delete result
  if [ ! -f "$OUT/delres-f901-nocommit" ]; then ifail "  INSTRUMENT FAILED: delres-f901-nocommit missing"
  elif newdel "$VER"; then
    if [ "$(cat "$OUT/delres-f901-nocommit")" = returned ] && python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1])<=60 else 1)' "$(cat "$OUT/deldur-f901-nocommit" 2>/dev/null)" 2>/dev/null; then ex "f901-nocommit delete released by #1044 (no delete verb), returned within 60 s (took $(cat "$OUT/deldur-f901-nocommit") s)" PASS
    else ex "f901-nocommit delete released by #1044 (no delete verb), returned within 60 s (delres=$(cat "$OUT/delres-f901-nocommit"), deldur=$(cat "$OUT/deldur-f901-nocommit" 2>/dev/null))" FAIL; fi
  elif [ "$(cat "$OUT/delres-f901-nocommit")" = returned ]; then echo "  SERIOUS FINDING: blocked delete completed"; ex "f901-nocommit delete NOT returned and finalizer still present" FAIL
  elif [ -s "$OUT/finalizers-f901-nocommit" ] && ! grep -q NotFound "$OUT/finalizers-f901-nocommit"; then echo "  f901-nocommit finalizers after the probe: $(cat "$OUT/finalizers-f901-nocommit")"; ex "f901-nocommit delete NOT returned and finalizer still present" PASS
  else ifail "  INSTRUMENT FAILED: finalizers-f901-nocommit empty or unreadable ($(cat "$OUT/finalizers-f901-nocommit" 2>/dev/null))"; fi
  [ "$(cat "$OUT/delres-f901-commit" 2>/dev/null)" = returned ] && ex "f901-commit delete returned" PASS || ex "f901-commit delete returned" FAIL
}
esc140
echo "outputs in $OUT"

# ---- verdict: every EXPECT line must be PASS, the #967 assertion must hold, and no instrument may have failed
nexp=$(/usr/bin/grep -c '' "$OUT/expect.txt" 2>/dev/null || true); npass=$(/usr/bin/grep -c ': PASS$' "$OUT/expect.txt" 2>/dev/null || true)
nins=$(/usr/bin/grep -c '' "$OUT/instrument-failed.txt" 2>/dev/null || true)
nexp=${nexp:-0}; npass=${npass:-0}; nins=${nins:-0}
if [ "$nexp" -gt 0 ] && [ "$npass" = "$nexp" ] && [ "$A967" = 1 ] && [ "$nins" = 0 ]; then
  echo "RESULT: $npass/$nexp expectations pass (plus the #967 assertion: holds)"; exit 0
fi
echo "RESULT: $npass/$nexp expectations pass (SOME FAILED, see above; #967 assertion holds=$A967, instrument failures=$nins)"; exit 1

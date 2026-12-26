#!/usr/bin/env bash
# orginfo: OrgInfo, the read-only lookup of an organization's numeric id, on a kind cluster (the caller's) + a FAKE GitHub (fake.py,
# run as a pod). No real GitHub, no real credential: the Secret holds the literal dummy-not-a-credential. The chart is rendered from
# the checkout (--root) with kinds={OrgInfo}, githubBaseUrl pointing at the fake.
#
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
# Exit 0 only if every expectation passes; output ends with a RESULT line. Typical runtime about 50 minutes (estimate).
#
# WHAT IT PROVES. The kind declares one verb, get. So: the id arrives in status; a name GitHub does not know is not Ready and nothing
# is written; a changed id behind the same name is followed; a failed read neither erases nor changes the id; deleting the CR
# sends nothing and does not need GitHub to answer. Requests are counted from the fake's own log, between markers.
#
# EXPECTATIONS (each prints an EXPECT line with what it got and what it wanted; "control" lines show the instrument can say otherwise)
#  E0     the generated CRD: spec has exactly configurationRef and org, org is required, status.id is an integer.
#  E1     id arrives: Ready=True, status.id and status.login as the fake answers (its spelling, not the CR's), at least 1 GET.
#  E2     read again: at least 2 GETs in a 420 s window without edits (the gaps are printed), still Ready with the same id.
#  E3     the name gets another id: status.id follows within 420 s, Ready=True.
#  E4     the read fails with 500: Ready=Unknown/ObserveFailed, status.id and status.login unchanged after a further 200 s.
#         CONTROL: when GitHub answers again with a new id, status follows and Ready=True.
#  E5     unknown name: Ready=False/CreateNotDeclared, no status.id, still so after 400 s with at least 2 GETs.
#         CONTROL: when the name appears, the same CR becomes Ready with its id.
#  E6     a known name disappears: Ready=False/CreateNotDeclared and status.id KEEPS the last value (documented in docs/usage.md).
#  E7     spec.org edited to another organization: status follows, Ready=True (the edit is not reported as one that cannot be applied).
#  E10    spec.org edited to an organization whose reads fail: not Ready, observedGeneration behind generation, the old values shown;
#         when it answers, new values, Ready and both generations equal. What shows in the first seconds is printed, not judged.
#         (E1 and E7 also check that observedGeneration equals generation once the values arrived.)
#  E8     delete, of a Ready CR, of a CR for an unknown name, and of a CR whose reads fail: each is gone within 120 s and is not read
#         again in the 400 s after.
#  E9     in the whole run no request but GET reached the fake. CONTROL: a DELETE and a POST sent by the run itself to a probe path are
#         in the log, so the fake does record writes.
set -uo pipefail
# has: grep that reads ALL input. 'grep -q' exits on the first match, the writer gets SIGPIPE and under pipefail the
# pipeline reads false although it matched. Use has, never grep -q, at the end of a pipeline.
has(){ /usr/bin/grep "$@" >/dev/null; }
export LC_ALL=C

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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/orginfo}"
mkdir -p "$OUT"
CTX="$context"; NS=krateo-system
CRD_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider-crds"
OASGEN_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider"
# python:3.12-alpine, multi-arch index digest; the fake only needs the stdlib
FAKE_IMAGE="docker.io/library/python:3.12-alpine@sha256:c5ba3deef00c7758561a0f03c26f44f10589263d40e732b8748e0d1f38f6dd89"
# a failed instrument is recorded as well as printed, so the final verdict cannot miss it
ifail(){ echo "$*"; echo "$*" >> "$OUT/instrument-failed.txt"; }

[[ "$VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-rc\.[1-9][0-9]*)?$ ]] || { echo "REFUSE: bad oasgen version '$VER'"; exit 2; }
K=(kubectl --context "$CTX" --request-timeout=60s); H=(helm --kube-context "$CTX")
FAKEURL=http://fake.krateo-system.svc.cluster.local:8080
ts(){ date -u +%FT%TZ; }
[ -f "$here/fake.py" ] || { echo "REFUSE: fake.py missing in $here"; exit 2; }
rm -f "$OUT/expect.txt" "$OUT/instrument-failed.txt"

if "${K[@]}" get crd restdefinitions.ogen.krateo.io >/dev/null 2>&1; then
  echo "exit 2: restdefinitions.ogen.krateo.io already exists in $CTX; this harness needs a kind cluster without oasgen-provider" >&2; exit 2
fi

W=$(mktemp -d)
cleanup(){ echo "[$(ts)] cleanup"; rm -rf "${W:?}"; }
trap cleanup EXIT; trap 'echo interrupted; exit 130' INT TERM
SHA=$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown); echo "$SHA" > "$OUT/branch.sha"; echo "chart from $root = $SHA; oasgen $VER; out $OUT"
cp -R "$root/chart" "$W/cb"; sed -i.bak 's/CHART_VERSION/0.0.0-probe/g;s/APP_VERSION/0.0.0-probe/g' "$W/cb/Chart.yaml"; rm -f "$W/cb/Chart.yaml.bak"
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
"${K[@]}" -n $NS wait --for=condition=Available deploy/fake --timeout=5m >/dev/null || { echo "fake not Available"; exit 4; }
fx(){ "${K[@]}" -n $NS exec deploy/fake -- "$@"; }
ctl(){ fx wget -q -T 5 -O /dev/null "http://127.0.0.1:8080/$1" 2>/dev/null || { ifail "INSTRUMENT FAILED: FAKE UNRESPONSIVE at $1: counts after this are NOT valid"; }; }
state(){ fx wget -q -T 5 -O - "http://127.0.0.1:8080/_state/$1" 2>/dev/null | jq -c '.names' 2>/dev/null; }
ctl _marker/probe
"${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake-marker.log" 2>&1
has '"p": "/_marker/probe"' "$OUT/fake-marker.log" || { ifail "INSTRUMENT FAILED: marker not in fake log"; exit 4; }
echo "[$(ts)] fake up, marker probe present"
"${K[@]}" -n $NS create secret generic gh-token --from-literal=token=dummy-not-a-credential >/dev/null || exit 4
"${H[@]}" install github-provider-kog "$W/cb" -n $NS --set 'kinds={OrgInfo}' --set githubBaseUrl=$FAKEURL --wait --timeout 10m >"$OUT/helm-install.log" 2>&1; rc=$?
echo "[$(ts)] helm install exit $rc"; [ $rc = 0 ] || { cat "$OUT/helm-install.log"; exit 4; }
RDN=github-provider-kog-orginfo
s=; for i in $(seq 1 45); do s=$("${K[@]}" -n $NS get restdefinition $RDN -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null); [ "$s" = True ] && break; sleep 20; done
echo "[$(ts)] RD orginfo Ready=$s"; [ "$s" = True ] || exit 4
"${K[@]}" -n $NS rollout status deploy/$RDN-controller --timeout=5m >/dev/null || exit 4
"${K[@]}" -n $NS get restdefinition $RDN -o yaml > "$OUT/rd-orginfo.yaml" 2>&1
RG=$("${K[@]}" -n $NS get restdefinition $RDN -o jsonpath='{.spec.resourceGroup}'); [ -n "$RG" ] || { ifail "INSTRUMENT FAILED: no resourceGroup on the OrgInfo RD"; exit 4; }
"${K[@]}" get crd -o json | jq -r --arg g "$RG" '.items[]|select(.spec.group==$g and (.spec.names.kind|endswith("Configuration")))|"\(.spec.names.kind) \(.spec.versions[0].name)"' > "$OUT/config-crds.txt"
NCFG=$(wc -l < "$OUT/config-crds.txt" | tr -d ' '); [ "$NCFG" = 1 ] || { ifail "INSTRUMENT FAILED: expected exactly one Configuration CRD in $RG, found $NCFG"; exit 4; }
read -r CFGKIND CFGVER < "$OUT/config-crds.txt"
"${K[@]}" apply -f - >/dev/null <<YAML || exit 4
apiVersion: $RG/$CFGVER
kind: $CFGKIND
metadata: {name: cfg, namespace: $NS}
spec: {authentication: {bearer: {tokenRef: {name: gh-token, namespace: $NS, key: token}}}}
YAML
ex(){ echo "  EXPECT $1: $2"; echo "$1: $2" >> "$OUT/expect.txt"; }
chk(){ local ok=0; [ "$3" = "$4" ] && ok=1; ex "$1 $2 (got [$3], want [$4])" $([ $ok = 1 ] && echo PASS || echo FAIL); }
atleast(){ local ok=0; [[ "$3" =~ ^[0-9]+$ ]] && [ "$3" -ge "$4" ] && ok=1; ex "$1 $2 (got [$3], want >= $4)" $([ $ok = 1 ] && echo PASS || echo FAIL); }
CRD=orginfoes.github.krateo.io
"${K[@]}" get crd $CRD -o json > "$OUT/crd.json" 2>"$OUT/.err" || { ifail "INSTRUMENT FAILED: no CRD $CRD: $(cat "$OUT/.err")"; exit 4; }
V=$(jq -r '.spec.versions[0].name' "$OUT/crd.json")
SCH='.spec.versions[0].schema.openAPIV3Schema.properties'
echo "== E0 the generated CRD"
chk E0a "spec properties" "$(jq -r "$SCH.spec.properties|keys|join(\",\")" "$OUT/crd.json")" configurationRef,org
chk E0b "org is required" "$(jq -r "$SCH.spec.required // [] | index(\"org\") != null" "$OUT/crd.json")" true
chk E0c "status.id type" "$(jq -r "$SCH.status.properties.id.type // \"ABSENT\"" "$OUT/crd.json")" integer

FL="$OUT/fake.log"
getlog(){ "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$FL" 2>&1; }
# win <jq filter on the sliced array> <from marker> <to marker>; prints MISSING when a marker is not in the log
win(){ jq -sr --arg a "$2" --arg b "$3" '(map(.p) | index("/_marker/"+$a)) as $i | (map(.p) | index("/_marker/"+$b)) as $j |
  if $i == null or $j == null then "MISSING" else (.[$i:$j] | '"$1"') end' "$FL"; }
nget(){ win 'map(select(.m == "GET" and .p == "/orgs/'"$1"'")) | length' "$2" "$3"; }
j(){ "${K[@]}" -n $NS get $CRD "$1" -o json 2>/dev/null; }
# "<Ready status>/<reason>" and "<status.id>/<status.login>" of one CR
rdy(){ j "$1" | jq -r '([.status.conditions[]?|select(.type=="Ready")][0]) as $c | "\($c.status // "-")/\($c.reason // "-")"'; }
idl(){ j "$1" | jq -r '"\(.status.id // "-")/\(.status.login // "-")"'; }
# wait_for <function> <cr> <want> <seconds>: polls until the value is the wanted one, prints the last value seen
wait_for(){ local end=$(( $(date +%s) + $4 )) got=; while :; do got=$($1 "$2"); [ "$got" = "$3" ] && break; [ "$(date +%s)" -ge "$end" ] && break; sleep 10; done; echo "$got"; }
mkcr(){ "${K[@]}" apply -f - >/dev/null <<YAML || { ifail "INSTRUMENT FAILED: apply $1"; exit 4; }
apiVersion: $RG/$V
kind: OrgInfo
metadata: {name: $1, namespace: $NS}
spec: {configurationRef: {name: cfg}, org: $2}
YAML
}
R=True/Available
# "equal", "behind" or "absent": status.observedGeneration against metadata.generation
og(){ j "$1" | jq -r 'if .status.observedGeneration == null then "absent" elif .status.observedGeneration < .metadata.generation then "behind" elif .status.observedGeneration == .metadata.generation then "equal" else "ahead" end'; }
# one line of what a client sees of one CR
seen(){ j "$1" | jq -c 'def c($t): ([.status.conditions[]?|select(.type==$t)][0]) | if . then "\(.status)/\(.reason)" else "-" end;
  {generation: .metadata.generation, observedGeneration: .status.observedGeneration, ready: c("Ready"), synced: c("Synced"), values: (.status|del(.conditions, .observedGeneration))}'; }
notready(){ local end=$(( $(date +%s) + 420 )) got=; while :; do got=$(rdy "$1"); case "$got" in True/*|-/-) ;; *) break ;; esac; [ "$(date +%s)" -ge "$end" ] && break; sleep 10; done; echo "$got"; }

echo "== E1 the id arrives"
ctl _set/probe-org/Probe-Org/1234567890; ctl _marker/e1a; mkcr info-a probe-org
chk E1a "Ready" "$(wait_for rdy info-a $R 600)" $R
ctl _marker/e1b; getlog
chk E1b "status id/login" "$(idl info-a)" 1234567890/Probe-Org
chk E1d "observedGeneration equals generation" "$(og info-a)" equal
atleast E1c "GETs until Ready" "$(nget probe-org e1a e1b)" 1

echo "== E2 read again, 420 s without edits"
ctl _marker/e2a; sleep 420; ctl _marker/e2b; getlog
echo "  seconds between the GETs in the window: $(win 'map(select(.m == "GET" and .p == "/orgs/probe-org") | .t) | [range(1;length) as $i | (.[$i] - .[$i-1]) | floor] | tostring' e2a e2b)"
atleast E2a "GETs in the window" "$(nget probe-org e2a e2b)" 2
chk E2b "Ready and id at the end" "$(rdy info-a) $(idl info-a)" "$R 1234567890/Probe-Org"

echo "== E3 the name gets another id"
ctl _set/probe-org/Probe-Org/222
chk E3a "status follows" "$(wait_for idl info-a 222/Probe-Org 420)" 222/Probe-Org
chk E3b "Ready" "$(wait_for rdy info-a $R 60)" $R

echo "== E4 the read fails"
ctl _marker/e4a; ctl _fail/probe-org
chk E4a "Ready while GitHub answers 500" "$(wait_for rdy info-a Unknown/ObserveFailed 420)" Unknown/ObserveFailed
sleep 200; ctl _marker/e4b; getlog
atleast E4b "GETs answered 500" "$(win 'map(select(.p == "/orgs/probe-org" and .s == 500)) | length' e4a e4b)" 2
chk E4c "status id/login kept after the failed reads" "$(idl info-a)" 222/Probe-Org
ctl _set/probe-org/Probe-Org/333; ctl _ok/probe-org
chk E4d "CONTROL: GitHub answers again with a new id, status follows" "$(wait_for idl info-a 333/Probe-Org 420)" 333/Probe-Org
chk E4e "CONTROL: Ready again" "$(wait_for rdy info-a $R 60)" $R

echo "== E5 unknown organization"
ctl _marker/e5a; mkcr info-ghost ghost-org
NF=False/CreateNotDeclared
chk E5a "Ready" "$(wait_for rdy info-ghost $NF 420)" $NF
ctl _marker/e5b; sleep 400; ctl _marker/e5c; getlog
atleast E5b "GETs in the 400 s after" "$(nget ghost-org e5b e5c)" 2
chk E5c "still not Ready, and no id" "$(rdy info-ghost) $(idl info-ghost)" "$NF -/-"
j info-ghost | jq -c '.status.conditions' > "$OUT/ghost-conditions.json"; echo "  conditions: $(cat "$OUT/ghost-conditions.json")"
ctl _set/ghost-org/Ghost-Org/444
chk E5d "CONTROL: the name appears, the same CR becomes Ready" "$(wait_for rdy info-ghost $R 420)" $R
chk E5e "CONTROL: with its id" "$(idl info-ghost)" 444/Ghost-Org

echo "== E6 a known name disappears"
ctl _del/probe-org
chk E6a "Ready" "$(wait_for rdy info-a $NF 420)" $NF
chk E6b "status keeps the last id/login" "$(idl info-a)" 333/Probe-Org

echo "== E7 spec.org edited"
ctl _set/other-org/Other-Org/555
"${K[@]}" -n $NS patch $CRD info-a --type merge -p '{"spec":{"org":"other-org"}}' >/dev/null || ifail "INSTRUMENT FAILED: E7 patch"
chk E7a "status follows the new name" "$(wait_for idl info-a 555/Other-Org 420)" 555/Other-Org
sleep 200
chk E7b "Ready, after a further resync" "$(rdy info-a)" $R
chk E7c "observedGeneration equals generation" "$(og info-a)" equal

echo "== E10 spec.org edited to an organization whose reads fail"
ctl _set/slow-org/Slow-Org/666; ctl _fail/slow-org
"${K[@]}" -n $NS patch $CRD info-a --type merge -p '{"spec":{"org":"slow-org"}}' >/dev/null || ifail "INSTRUMENT FAILED: E10 patch"
# recorded, not judged: the first seconds after the edit
for s in 0 2 3 5; do sleep $s; echo "  after a further $s s: $(seen info-a)"; done 2>&1 | tee "$OUT/first-seconds.txt"
got=$(notready info-a); sleep 200
chk E10a "Ready while the new organization cannot be read is not True" "$(case "$(rdy info-a)" in True/*) echo True ;; *) echo not-True ;; esac)" not-True
chk E10b "observedGeneration stays behind generation" "$(og info-a)" behind
chk E10c "and the old values are still shown" "$(idl info-a)" '555/Other-Org'
echo "  while failing: $(seen info-a)"
ctl _ok/slow-org
chk E10d "the organization answers: the new values" "$(wait_for idl info-a '666/Slow-Org' 600)" '666/Slow-Org'
chk E10e "Ready" "$(wait_for rdy info-a $R 120)" $R
chk E10f "observedGeneration equals generation again" "$(wait_for og info-a equal 60)" equal

echo "== E8 delete"
mkcr info-missing never-org
chk E8-setup-a "the CR for an unknown name is not Ready" "$(wait_for rdy info-missing $NF 420)" $NF
ctl _fail/ghost-org
chk E8-setup-b "the CR whose reads fail" "$(wait_for rdy info-ghost Unknown/ObserveFailed 420)" Unknown/ObserveFailed
gone(){ local end=$(( $(date +%s) + 120 )); while [ "$(date +%s)" -lt "$end" ]; do
  if "${K[@]}" -n $NS get $CRD "$1" >/dev/null 2>"$OUT/.err"; then :; elif has NotFound "$OUT/.err"; then echo yes; return; fi; sleep 5; done; echo no; }
for c in info-a info-missing info-ghost; do
  "${K[@]}" -n $NS delete $CRD $c --wait=false >/dev/null || ifail "INSTRUMENT FAILED: delete $c"
done
chk E8a "the Ready CR is gone" "$(gone info-a)" yes
chk E8b "the CR for an unknown name is gone" "$(gone info-missing)" yes
chk E8c "the CR whose reads fail is gone" "$(gone info-ghost)" yes
sleep 20; ctl _marker/e8a; sleep 400; ctl _marker/e8b; getlog
chk E8d "requests for the three names in the 400 s after" "$(win 'map(select(.p == "/orgs/slow-org" or .p == "/orgs/other-org" or .p == "/orgs/never-org" or .p == "/orgs/ghost-org")) | length' e8a e8b)" 0

echo "== E9 no write"
getlog
chk E9a "requests that are not GET in the whole run" "$(jq -sr '[.[]|select(.m != "GET")]|length' "$FL")" 0
fx python -c 'import urllib.request
for m in ("DELETE","POST"):
    try: urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:8080/probe-write", method=m), timeout=5)
    except urllib.error.HTTPError: pass' || ifail "INSTRUMENT FAILED: the control writes were not sent"
getlog
chk E9b "CONTROL: the run's own DELETE and POST are recorded" "$(jq -sr '[.[]|select(.m != "GET" and .p == "/probe-write")|.m]|sort|join(",")' "$FL")" DELETE,POST
echo "outputs in $OUT"

# ---- verdict: every EXPECT line must be PASS and no instrument may have failed
nexp=$(/usr/bin/grep -c '' "$OUT/expect.txt" 2>/dev/null || true); npass=$(/usr/bin/grep -c ': PASS$' "$OUT/expect.txt" 2>/dev/null || true)
nins=$(/usr/bin/grep -c '' "$OUT/instrument-failed.txt" 2>/dev/null || true)
nexp=${nexp:-0}; npass=${npass:-0}; nins=${nins:-0}
if [ "$nexp" -gt 0 ] && [ "$npass" = "$nexp" ] && [ "$nins" = 0 ]; then echo "RESULT: $npass/$nexp expectations pass"; exit 0; fi
echo "RESULT: $npass/$nexp expectations pass (SOME FAILED, see above; instrument failures=$nins)"; exit 1

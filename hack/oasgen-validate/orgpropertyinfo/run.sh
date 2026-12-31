#!/usr/bin/env bash
# orgpropertyinfo: OrgPropertyInfo, the read-only list of an organization's custom property definitions, on a kind cluster (the
# caller's) + a FAKE GitHub (fake.py, run as a pod). No real GitHub, no real credential: the Secret holds the literal
# dummy-not-a-credential. The chart is rendered from the checkout (--root) with kinds={OrgPropertyInfo}.
#
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
# NEEDS oasgen-provider >= 1.25.0. For an older version it says so in its RESULT line, runs nothing and exits 0.
# Exit 0 only if every expectation passes; output ends with a RESULT line. Typical runtime about 80 minutes (estimate).
#
# EXPECTATIONS
#  P0     CONTROL for the version requirement: the CRDs of oasgen-provider 1.24.0 refuse the RestDefinition, naming pagination.
#  P1     the generated CRD: spec has exactly configurationRef and org; status.count is an integer, status.names a list of strings.
#  P2     three definitions: Ready=True, count 3, names in GitHub's order (not sorted).
#  P3     an organization with NO definitions (GitHub answers []): Ready=True, count 0 and names [], both present in status.
#  P4     the list grows, then empties: status follows both, and ends at count 0, names [].
#  P5     the read fails: 500, a 403 for missing rights, a 403 for the rate limit, 404. count and names keep the last value in
#         every case and Ready is not True. CONTROL after each: with GitHub answering again, Ready=True and status follows.
#  P6     GitHub announces a next page for ever: Ready=False with a Pagination reason, the last list is kept.
#  P7     a successful read after a successful read: whether anything in the object moves is PRINTED (not an expectation).
#  P10    (runs before P8) spec.org edited to an organization whose reads fail: not Ready, observedGeneration behind generation, the old
#         list shown; when it answers, the new list, Ready and both generations equal. The first seconds are printed, not judged.
#         (P2 also checks that observedGeneration equals generation once the list arrived.)
#  P8     delete: the CR is gone within 120 s and is not read in the 400 s after.
#  P11    (runs last) a list in two pages whose rows hold whole numbers, also in a nested object. From 1.26.0: Ready=True, the names
#         of both pages, no restart of the controller. CONTROL below 1.26.0, where such a row ends the controller: its log has the
#         panic, so this step can tell the two apart. GitHub's own rows hold no numbers and come in one page.
#  P9     no request but GET reached the fake. CONTROL: a DELETE and a POST sent by the run itself are in the log.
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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/orgpropertyinfo}"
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
if [ "$(printf '%s\n' 1.25.0 "${VER%%-*}" | sort -V | head -n 1)" != 1.25.0 ]; then
  echo "RESULT: not run: OrgPropertyInfo needs oasgen-provider >= 1.25.0, got $VER"; exit 0
fi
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
ex(){ echo "  EXPECT $1: $2"; echo "$1: $2" >> "$OUT/expect.txt"; }
echo "== P0 CONTROL: oasgen-provider 1.24.0 refuses the RestDefinition"
mkdir -p "$W/old"; helm pull "$CRD_CHART" --version 1.24.0 --untar --untardir "$W/old" >/dev/null || exit 4
"${K[@]}" apply -f "$W/old/oasgen-provider-crds/templates/" >/dev/null || exit 4
"${K[@]}" wait --for=condition=Established crd/restdefinitions.ogen.krateo.io --timeout=60s >/dev/null || exit 4
helm template github-provider-kog "$W/cb" -n $NS --set 'kinds={OrgPropertyInfo}' -s templates/rd-orgpropertyinfo.yaml > "$W/rd.yaml" || exit 4
"${K[@]}" apply --dry-run=server --validate=strict -f "$W/rd.yaml" > "$OUT/p0.log" 2>&1; prc=$?
if [ $prc != 0 ] && has 'pagination can only be set' "$OUT/p0.log"; then ex "P0 refused at 1.24.0, naming pagination" PASS; else ex "P0 refused at 1.24.0, naming pagination (exit $prc: $(head -c 300 "$OUT/p0.log"))" FAIL; fi
"${K[@]}" delete -f "$W/old/oasgen-provider-crds/templates/" --wait --timeout=120s >/dev/null || exit 4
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
ctl _marker/probe
"${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake-marker.log" 2>&1
has '"p": "/_marker/probe"' "$OUT/fake-marker.log" || { ifail "INSTRUMENT FAILED: marker not in fake log"; exit 4; }
echo "[$(ts)] fake up, marker probe present"
"${K[@]}" -n $NS create secret generic gh-token --from-literal=token=dummy-not-a-credential >/dev/null || exit 4
"${H[@]}" install github-provider-kog "$W/cb" -n $NS --set 'kinds={OrgPropertyInfo}' --set githubBaseUrl=$FAKEURL --wait --timeout 10m >"$OUT/helm-install.log" 2>&1; rc=$?
echo "[$(ts)] helm install exit $rc"; [ $rc = 0 ] || { cat "$OUT/helm-install.log"; exit 4; }
RDN=github-provider-kog-orgpropertyinfo
s=; for i in $(seq 1 45); do s=$("${K[@]}" -n $NS get restdefinition $RDN -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null); [ "$s" = True ] && break; sleep 20; done
echo "[$(ts)] RD orgpropertyinfo Ready=$s"; [ "$s" = True ] || exit 4
"${K[@]}" -n $NS rollout status deploy/$RDN-controller --timeout=5m >/dev/null || exit 4
"${K[@]}" -n $NS get restdefinition $RDN -o yaml > "$OUT/rd-orgpropertyinfo.yaml" 2>&1
RG=$("${K[@]}" -n $NS get restdefinition $RDN -o jsonpath='{.spec.resourceGroup}'); [ -n "$RG" ] || { ifail "INSTRUMENT FAILED: no resourceGroup on the OrgPropertyInfo RD"; exit 4; }
"${K[@]}" get crd -o json | jq -r --arg g "$RG" '.items[]|select(.spec.group==$g and (.spec.names.kind|endswith("Configuration")))|"\(.spec.names.kind) \(.spec.versions[0].name)"' > "$OUT/config-crds.txt"
NCFG=$(wc -l < "$OUT/config-crds.txt" | tr -d ' '); [ "$NCFG" = 1 ] || { ifail "INSTRUMENT FAILED: expected exactly one Configuration CRD in $RG, found $NCFG"; exit 4; }
read -r CFGKIND CFGVER < "$OUT/config-crds.txt"
"${K[@]}" apply -f - >/dev/null <<YAML || exit 4
apiVersion: $RG/$CFGVER
kind: $CFGKIND
metadata: {name: cfg, namespace: $NS}
spec: {authentication: {bearer: {tokenRef: {name: gh-token, namespace: $NS, key: token}}}}
YAML
chk(){ local ok=0; [ "$3" = "$4" ] && ok=1; ex "$1 $2 (got [$3], want [$4])" $([ $ok = 1 ] && echo PASS || echo FAIL); }
atleast(){ local ok=0; [[ "$3" =~ ^[0-9]+$ ]] && [ "$3" -ge "$4" ] && ok=1; ex "$1 $2 (got [$3], want >= $4)" $([ $ok = 1 ] && echo PASS || echo FAIL); }
CRD=orgpropertyinfoes.github.krateo.io
"${K[@]}" get crd $CRD -o json > "$OUT/crd.json" 2>"$OUT/.err" || { ifail "INSTRUMENT FAILED: no CRD $CRD: $(cat "$OUT/.err")"; exit 4; }
V=$(jq -r '.spec.versions[0].name' "$OUT/crd.json")
SCH='.spec.versions[0].schema.openAPIV3Schema.properties'
echo "== P1 the generated CRD"
chk P1a "spec properties" "$(jq -r "$SCH.spec.properties|keys|join(\",\")" "$OUT/crd.json")" configurationRef,org
chk P1b "status.count type" "$(jq -r "$SCH.status.properties.count.type // \"ABSENT\"" "$OUT/crd.json")" integer
chk P1c "status.names type" "$(jq -r "$SCH.status.properties.names | \"\(.type)/\(.items.type)\"" "$OUT/crd.json")" array/string

FL="$OUT/fake.log"
getlog(){ "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$FL" 2>&1; }
win(){ jq -sr --arg a "$2" --arg b "$3" '(map(.p) | index("/_marker/"+$a)) as $i | (map(.p) | index("/_marker/"+$b)) as $j |
  if $i == null or $j == null then "MISSING" else (.[$i:$j] | '"$1"') end' "$FL"; }
# requests for one organization's definitions, with or without a query
of(){ echo 'map(select(.p | split("?")[0] == "/orgs/'"$1"'/properties/schema"))'; }
j(){ "${K[@]}" -n $NS get $CRD "$1" -o json 2>/dev/null; }
rdy(){ j "$1" | jq -r '([.status.conditions[]?|select(.type=="Ready")][0]) as $c | "\($c.status // "-")/\($c.reason // "-")"'; }
# "<count> <names as JSON>"; an absent field prints as "absent", which is not 0 and not []
val(){ j "$1" | jq -rc '(.status // {}) as $s | "\(if $s|has("count") then $s.count else "absent" end) \(if $s|has("names") then ($s.names|tojson) else "absent" end)"'; }
wait_for(){ local end=$(( $(date +%s) + $4 )) got=; while :; do got=$($1 "$2"); [ "$got" = "$3" ] && break; [ "$(date +%s)" -ge "$end" ] && break; sleep 10; done; echo "$got"; }
notready(){ local end=$(( $(date +%s) + 420 )) got=; while :; do got=$(rdy "$1"); case "$got" in True/*|-/-) ;; *) break ;; esac; [ "$(date +%s)" -ge "$end" ] && break; sleep 10; done; echo "$got"; }
mkcr(){ "${K[@]}" apply -f - >/dev/null <<YAML || { ifail "INSTRUMENT FAILED: apply $1"; exit 4; }
apiVersion: $RG/$V
kind: OrgPropertyInfo
metadata: {name: $1, namespace: $NS}
spec: {configurationRef: {name: cfg}, org: $2}
YAML
}
R=True/Available
THREE='3 ["zeta","alpha","mid"]'
# "equal", "behind" or "absent": status.observedGeneration against metadata.generation
og(){ j "$1" | jq -r 'if .status.observedGeneration == null then "absent" elif .status.observedGeneration < .metadata.generation then "behind" elif .status.observedGeneration == .metadata.generation then "equal" else "ahead" end'; }
# one line of what a client sees of one CR
seen(){ j "$1" | jq -c 'def c($t): ([.status.conditions[]?|select(.type==$t)][0]) | if . then "\(.status)/\(.reason)" else "-" end;
  {generation: .metadata.generation, observedGeneration: .status.observedGeneration, ready: c("Ready"), synced: c("Synced"), values: (.status|del(.conditions, .observedGeneration))}'; }

echo "== P2 three definitions"
ctl _set/full-org/zeta,alpha,mid; mkcr info-full full-org
chk P2a "Ready" "$(wait_for rdy info-full $R 600)" $R
chk P2b "count and names, in GitHub's order" "$(val info-full)" "$THREE"
chk P2c "observedGeneration equals generation" "$(og info-full)" equal

echo "== P3 no definitions"
ctl _set/empty-org/-; mkcr info-empty empty-org
chk P3a "Ready on an empty list" "$(wait_for rdy info-empty $R 420)" $R
chk P3b "count 0 and names [], both present" "$(val info-empty)" '0 []'

echo "== P4 the list grows, then empties"
ctl _set/empty-org/one
chk P4a "status follows the first definition" "$(wait_for val info-empty '1 ["one"]' 420)" '1 ["one"]'
ctl _set/empty-org/-
chk P4b "status follows back to nothing" "$(wait_for val info-empty '0 []' 420)" '0 []'
chk P4c "Ready" "$(rdy info-empty)" $R

echo "== P5 the read fails"
# fail_case <id> <mode> <wanted Ready, or ANY for not True and not AuthorizationDenied> <new names after recovery>
fail_case(){
  local before got
  before=$(val info-full); ctl _marker/$1a; ctl _fail/full-org/$2
  got=$(notready info-full); sleep 200; got=$(rdy info-full); ctl _marker/$1b; getlog
  if [ "$3" = ANY ]; then
    case "$got" in True/*|*/AuthorizationDenied) ex "$1 Ready during $2 (got [$got], want not True and not AuthorizationDenied)" FAIL ;; *) ex "$1 Ready during $2 (got [$got], want not True and not AuthorizationDenied)" PASS ;; esac
  else chk $1 "Ready during $2" "$got" "$3"; fi
  atleast $1-reads "reads answered with the failure" "$(win "$(of full-org) | map(select(.s != 200)) | length" $1a $1b)" 1
  chk $1-kept "count and names unchanged" "$(val info-full)" "$before"
  j info-full | jq -c '.status.conditions' > "$OUT/conditions-$2.json"; echo "  conditions during $2: $(cat "$OUT/conditions-$2.json")"
  ctl _set/full-org/$4; ctl _ok/full-org
  chk $1-control "CONTROL: GitHub answers again, Ready" "$(wait_for rdy info-full $R 600)" $R
  local want; want="$(echo "$4" | jq -Rrc 'split(",") | "\(length) \(tojson)"')"
  chk $1-control2 "CONTROL: and status follows" "$(wait_for val info-full "$want" 420)" "$want"
}
fail_case P5a 500 Unknown/ObserveFailed a1,a2
fail_case P5b forbidden False/AuthorizationDenied b1,b2,b3
fail_case P5c ratelimit ANY c1
fail_case P5d 404 False/CreateNotDeclared zeta,alpha,mid

echo "== P6 a next page for ever"
ctl _fail/full-org/endless
got=$(notready info-full)
case "$got" in False/Pagination*) ex "P6a Ready (got [$got])" PASS ;; *) ex "P6a Ready (got [$got], want False/Pagination...)" FAIL ;; esac
chk P6b "the last list is kept" "$(val info-full)" "$THREE"
ctl _ok/full-org
chk P6c "CONTROL: Ready again" "$(wait_for rdy info-full $R 600)" $R

echo "== P7 what moves on a further successful read (information)"
snap(){ j info-full | jq -c '{resourceVersion: .metadata.resourceVersion, conditions: [.status.conditions[] | {type, status, lastTransitionTime}], observedGeneration: .status.observedGeneration}'; }
s1=$(snap); ctl _marker/p7a; sleep 420; ctl _marker/p7b; getlog; s2=$(snap)
atleast P7a "reads in the window" "$(win "$(of full-org) | length" p7a p7b)" 2
echo "  before: $s1"; echo "  after:  $s2"

echo "== P10 spec.org edited to an organization whose reads fail"
chk P10-setup "observedGeneration equals generation before the edit" "$(og info-full)" equal
ctl _set/moved-org/m1,m2; ctl _fail/moved-org/500
"${K[@]}" -n $NS patch $CRD info-full --type merge -p '{"spec":{"org":"moved-org"}}' >/dev/null || ifail "INSTRUMENT FAILED: P10 patch"
# recorded, not judged: the first seconds after the edit
for s in 0 2 3 5; do sleep $s; echo "  after a further $s s: $(seen info-full)"; done 2>&1 | tee "$OUT/first-seconds.txt"
got=$(notready info-full); sleep 200
chk P10a "Ready while the new organization cannot be read is not True" "$(case "$(rdy info-full)" in True/*) echo True ;; *) echo not-True ;; esac)" not-True
chk P10b "observedGeneration stays behind generation" "$(og info-full)" behind
chk P10c "and the old values are still shown" "$(val info-full)" '3 ["zeta","alpha","mid"]'
echo "  while failing: $(seen info-full)"
ctl _ok/moved-org
chk P10d "the organization answers: the new values" "$(wait_for val info-full '2 ["m1","m2"]' 600)" '2 ["m1","m2"]'
chk P10e "Ready" "$(wait_for rdy info-full $R 120)" $R
chk P10f "observedGeneration equals generation again" "$(wait_for og info-full equal 60)" equal

echo "== P8 delete"
gone(){ local end=$(( $(date +%s) + 120 )); while [ "$(date +%s)" -lt "$end" ]; do
  if "${K[@]}" -n $NS get $CRD "$1" >/dev/null 2>"$OUT/.err"; then :; elif has NotFound "$OUT/.err"; then echo yes; return; fi; sleep 5; done; echo no; }
for c in info-full info-empty; do "${K[@]}" -n $NS delete $CRD $c --wait=false >/dev/null || ifail "INSTRUMENT FAILED: delete $c"; done
chk P8a "the CR is gone" "$(gone info-full)" yes
chk P8b "the CR with the empty list is gone" "$(gone info-empty)" yes
sleep 20; ctl _marker/p8a; sleep 400; ctl _marker/p8b; getlog
chk P8c "requests in the 400 s after" "$(win 'map(select(.p | startswith("/orgs/"))) | length' p8a p8b)" 0

echo "== P9 no write"
getlog
chk P9a "requests that are not GET in the whole run" "$(jq -sr '[.[]|select(.m != "GET")]|length' "$FL")" 0
fx python -c 'import urllib.request
for m in ("DELETE","POST"):
    try: urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:8080/probe-write", method=m), timeout=5)
    except urllib.error.HTTPError: pass' || ifail "INSTRUMENT FAILED: the control writes were not sent"
getlog
chk P9b "CONTROL: the run's own DELETE and POST are recorded" "$(jq -sr '[.[]|select(.m != "GET" and .p == "/probe-write")|.m]|sort|join(",")' "$FL")" DELETE,POST
echo "== P11 two pages, whole numbers in the rows"
DEP=deploy/$RDN-controller
panics(){ { "${K[@]}" -n $NS logs $DEP --tail=-1; "${K[@]}" -n $NS logs $DEP --tail=-1 --previous; } 2>/dev/null > "$OUT/controller-p11.log"; /usr/bin/grep -c 'cannot deep copy int' "$OUT/controller-p11.log" || true; }
restarts(){ "${K[@]}" -n $NS get pods -o json | jq -r --arg p "$RDN-controller-" '[.items[]|select(.metadata.name|startswith($p))|.status.containerStatuses[]?.restartCount]|if length==0 then "no pod" else add end'; }
ctl _set/paged-org/p1,p2,p3; ctl _pages/paged-org/2
chk P11a "CONTROL: the fake's second page has a number in the row and in its nested object" "$(fx wget -q -T 5 -O - 'http://127.0.0.1:8080/orgs/paged-org/properties/schema?page=2' | jq -c 'map([.id, .source.position])')" '[[1002,2]]'
before=$(restarts); ctl _marker/p11a; mkcr info-paged paged-org
if [ "$(printf '%s\n' 1.26.0 "${VER%%-*}" | sort -V | head -n 1)" = 1.26.0 ]; then
  chk P11b "Ready" "$(wait_for rdy info-paged $R 600)" $R
  chk P11c "count and names of both pages" "$(val info-paged)" '3 ["p1","p2","p3"]'
  sleep 200; ctl _marker/p11b; getlog
  atleast P11d "reads of page 2, over more than one resync" "$(win 'map(select(.p | test("^/orgs/paged-org/.*[?&]page=2(&|$)"))) | length' p11a p11b)" 2
  chk P11e "still Ready" "$(rdy info-paged)" $R
  chk P11f "restarts of the controller during this step" "$(restarts)" "$before"
  chk P11g "panics in its log" "$(panics)" 0
else
  end=$(( $(date +%s) + 420 )); n=0; while [ "$(date +%s)" -lt "$end" ]; do n=$(panics); [ "$n" -gt 0 ] && break; sleep 10; done
  atleast P11b "CONTROL: below 1.26.0 the controller panics on such a row" "$n" 1
  echo "  seen: ready $(rdy info-paged), restarts $before -> $(restarts)"; /usr/bin/grep -m 2 'cannot deep copy int' "$OUT/controller-p11.log" | cut -c1-300
fi
echo "outputs in $OUT"

# ---- verdict: every EXPECT line must be PASS and no instrument may have failed
nexp=$(/usr/bin/grep -c '' "$OUT/expect.txt" 2>/dev/null || true); npass=$(/usr/bin/grep -c ': PASS$' "$OUT/expect.txt" 2>/dev/null || true)
nins=$(/usr/bin/grep -c '' "$OUT/instrument-failed.txt" 2>/dev/null || true)
nexp=${nexp:-0}; npass=${npass:-0}; nins=${nins:-0}
if [ "$nexp" -gt 0 ] && [ "$npass" = "$nexp" ] && [ "$nins" = 0 ]; then echo "RESULT: $npass/$nexp expectations pass"; exit 0; fi
echo "RESULT: $npass/$nexp expectations pass (SOME FAILED, see above; instrument failures=$nins)"; exit 1

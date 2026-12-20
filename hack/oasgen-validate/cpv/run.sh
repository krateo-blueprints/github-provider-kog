#!/usr/bin/env bash
# cpv: RepoCustomPropertyValue, one custom property of one repository, on a kind cluster (the caller's) + a FAKE GitHub (fake.py, run as a pod).
# No real GitHub, no real credential: the Secret holds the literal dummy-not-a-credential. The chart is rendered from the checkout
# (--root) with kinds={RepoCustomPropertyValue}, githubBaseUrl pointing at the fake.
#
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
# Exit 0 only if every expectation passes; output ends with a RESULT line. Typical runtime about 50 minutes.
#
# WHAT IT MEASURES. Whether a value changed (or unset) on GitHub is put back by the controller. By design it is: the kind's
# compareScope is `updatable` and observe is a findby by property_name over GET /repos/{owner}/{repo}/properties/values. A changed value
# should cause one update PATCH, an unset value (absent from the listing) one create PATCH, and a different property that no CR owns
# should be left alone (GitHub's PATCH merges). Earlier measurements covered CRD shape, order, case and delete only.
#
# The fake (fake.py) behaves like GitHub as measured: the listing is an unpaged array of {property_name, value} for the SET properties
# only, multi_select values come back SORTED, PATCH merges, value null unsets, an undefined name is 422 "Unexpected property". Out-of-band
# changes go through a test-only admin endpoint (/_oob, not under /repos) whose log lines carry "admin": true, so a PATCH count is the
# controller's alone. Requests are counted from the fake's own log (JSON lines), between markers the run writes with GET /_marker/<name>.
#
# Two CRs on repo kog-cpv-a: cpv-tier (service-tier, a string, value tier-1) and cpv-tags (tags, multi_select, values sent UNSORTED
# [zeta, alpha, mango]; the fake returns [alpha, mango, zeta]). A third property, other-prop, is defined on the fake and owned by no CR.
#
# EXPECTATIONS (each prints an EXPECT line with what it got and what it wanted)
#  E1a-b  create, string: exactly 1 PATCH between `start` and `ready` for service-tier, whose body is exactly
#         {"properties":[{"property_name":"service-tier","value":"tier-1"}]}; E1c at least 1 observe GET came before it.
#  E1d-e  create, multi_select: exactly 1 PATCH for tags, body exactly {"properties":[{"property_name":"tags","value":<the spec order>}]};
#         E1f at least 1 observe GET came before it; E1g both CRs Ready=True.
#  E1h    CONTROL for E2: the first GET after the tags PATCH returned the values in a DIFFERENT order (positional_equal=false) and the same
#         set (set_equal=true). A positional comparison would call that drift. Printed.
#  E2a-c  convergence: 0 PATCHes in a 660 s window after Ready, at least 3 observe GETs (the denominator), both CRs still Ready.
#  E3a-b  out-of-band CHANGE of service-tier (tier-1 to tier-9): restored on the fake within 420 s, by exactly 1 PATCH carrying tier-1,
#         and no other PATCH in the window; E3c Ready=True afterwards.
#  E3d-e  out-of-band UNSET of service-tier (absent from the listing): restored within 420 s, by exactly 1 PATCH carrying tier-1 (and no
#         other); E3f Ready=True afterwards.
#  E3g-h  a 380 s hold afterwards: 0 PATCHes, at least 2 GETs.
#  E4a-c  a spec edit of value to tier-2: the fake holds tier-2 within 420 s, by exactly 1 PATCH carrying tier-2 (and no other); then a
#         380 s hold with 0 PATCHes and at least 2 GETs.
#  E5a-c  out-of-band edit of other-prop (no CR owns it): a 400 s hold with 0 PATCHes, at least 2 GETs, and other-prop still holds the
#         out-of-band value on the fake (the controller does not fight a property it does not own).
#  E6a-e  delete of cpv-tier: the CR is gone within 300 s, by exactly 1 PATCH in the window, with body exactly
#         {"properties":[{"property_name":"service-tier","value":null}]}; service-tier is unset on the fake, other-prop and tags are
#         untouched.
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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/cpv}"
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
ctl _marker/probe
"${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake-marker.log" 2>&1
has '"p": "/_marker/probe"' "$OUT/fake-marker.log" || { ifail "INSTRUMENT FAILED: marker not in fake log"; exit 4; }
echo "[$(ts)] fake up, marker probe present"
"${K[@]}" -n $NS create secret generic gh-token --from-literal=token=dummy-not-a-credential >/dev/null || exit 4
"${H[@]}" install github-provider-kog "$W/cb" -n $NS --set 'kinds={RepoCustomPropertyValue}' --set githubBaseUrl=$FAKEURL --wait --timeout 10m >"$OUT/helm-install.log" 2>&1; rc=$?
echo "[$(ts)] helm install exit $rc"; [ $rc = 0 ] || { cat "$OUT/helm-install.log"; exit 4; }
s=; for i in $(seq 1 45); do s=$("${K[@]}" -n $NS get restdefinition github-provider-kog-repocustompropertyvalue -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null); [ "$s" = True ] && break; sleep 20; done
echo "[$(ts)] RD repocustompropertyvalue Ready=$s"; [ "$s" = True ] || exit 4
"${K[@]}" -n $NS rollout status deploy/github-provider-kog-repocustompropertyvalue-controller --timeout=5m >/dev/null || exit 4
"${K[@]}" -n $NS get restdefinition github-provider-kog-repocustompropertyvalue -o yaml > "$OUT/rd-repocustompropertyvalue.yaml" 2>&1
RG=$("${K[@]}" -n $NS get restdefinition github-provider-kog-repocustompropertyvalue -o jsonpath='{.spec.resourceGroup}'); [ -n "$RG" ] || { ifail "INSTRUMENT FAILED: no resourceGroup on the RepoCustomPropertyValue RD"; exit 4; }
"${K[@]}" get crd -o json | jq -r --arg g "$RG" '.items[]|select(.spec.group==$g and (.spec.names.kind|endswith("Configuration")))|"\(.spec.names.kind) \(.spec.versions[0].name)"' > "$OUT/config-crds.txt"
NCFG=$(wc -l < "$OUT/config-crds.txt" | tr -d ' '); echo "  configuration CRDs in group $RG: $NCFG: $(tr '\n' ';' < "$OUT/config-crds.txt")"
[ "$NCFG" = 1 ] || { ifail "INSTRUMENT FAILED: expected exactly one Configuration CRD in $RG, found $NCFG"; exit 4; }
read -r CFGKIND CFGVER < "$OUT/config-crds.txt"
"${K[@]}" apply -f - >/dev/null <<YAML || exit 4
apiVersion: $RG/$CFGVER
kind: $CFGKIND
metadata: {name: cfg, namespace: $NS}
spec: {authentication: {bearer: {tokenRef: {name: gh-token, namespace: $NS, key: token}}}}
YAML
ex(){ echo "  EXPECT $1: $2"; echo "$1: $2" >> "$OUT/expect.txt"; }
chk(){ local ok=0; [ "$3" = "$4" ] && ok=1; ex "$1 $2 (got [$3], want [$4])" $([ $ok = 1 ] && echo PASS || echo FAIL); }

CRD=$("${K[@]}" get crd -o json | jq -r '.items[]|select(.spec.names.kind=="RepoCustomPropertyValue")|.metadata.name')
[ -n "$CRD" ] || { ifail "INSTRUMENT FAILED: no CRD of kind RepoCustomPropertyValue"; exit 4; }
"${K[@]}" get crd "$CRD" -o json > "$OUT/crd.json" 2>&1
V=$(jq -r '.spec.versions[0].name' "$OUT/crd.json")
{ [ -s "$OUT/crd.json" ] && [ "$V" != null ]; } || ifail "INSTRUMENT FAILED: CRD capture empty"

# ---- the log helpers. The fake logs one JSON object per line; a window is the slice between two markers.
FL="$OUT/fake.log"
getlog(){ "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$FL" 2>&1; }
# win <jq filter on the sliced array> <from marker> <to marker>; prints MISSING when a marker is not in the log
win(){ jq -sr --arg a "$2" --arg b "$3" '(map(.p) | index("/_marker/"+$a)) as $i | (map(.p) | index("/_marker/"+$b)) as $j |
  if $i == null or $j == null then "MISSING" else (.[$i:$j] | '"$1"') end' "$FL"; }
REPO=kog-cpv-a; PP="/repos/probe-owner/$REPO/properties/values"
TIER=service-tier; TAGS=tags; OTHER=other-prop
sel_patch='map(select(.m == "PATCH" and .p == "'"$PP"'"))'; sel_get='map(select(.m == "GET" and .p == "'"$PP"'"))'
sel_patch_of(){ echo 'map(select(.m == "PATCH" and .p == "'"$PP"'" and (.body.properties[0].property_name == "'"$1"'")))'; }
npatch(){ win "$sel_patch | length" "$1" "$2"; }                      # all controller PATCHes in a window
npatch_of(){ win "$(sel_patch_of "$1") | length" "$2" "$3"; }         # ... for one property
nget(){ win "$sel_get | length" "$1" "$2"; }
lastbody(){ win "$sel_patch | last | .body | tojson" "$1" "$2"; }
state(){ fx wget -q -T 5 -O - "http://127.0.0.1:8080/_state/$1" 2>/dev/null | jq -c '.properties' 2>/dev/null; }
pval(){ state $REPO | jq -c --arg p "$1" '.[$p] // null' 2>/dev/null; }   # one property's value on the fake, null when unset
rdy(){ "${K[@]}" -n $NS get $CRD "$1" -o json 2>/dev/null | jq -r '[.status.conditions[]?|select(.type=="Ready")][0].status // "-"'; }
wait_val(){ # <property> <want compact JSON> <seconds>; echoes yes|no
  local end=$(( $(date +%s) + $3 )) got
  while [ "$(date +%s)" -lt "$end" ]; do got=$(pval "$1"); [ "$got" = "$2" ] && { echo yes; return; }; sleep 10; done; echo no; }
wait_ready(){ # <cr> <seconds>; echoes the last Ready status. Ready lags the write by one observe (the CR is Ready=False while the value is absent or differs).
  local end=$(( $(date +%s) + $2 )) r=-
  while [ "$(date +%s)" -lt "$end" ]; do r=$(rdy "$1"); [ "$r" = True ] && break; sleep 10; done; echo "$r"; }
geq2(){ [ "$1" != MISSING ] && [ "$1" -ge "$2" ] && echo PASS || echo FAIL; }
body_of(){ jq -cn --arg p "$1" --argjson v "$2" '{properties:[{property_name:$p,value:$v}]}'; }

TAGS_SPEC='["zeta","alpha","mango"]'; TAGS_SORTED='["alpha","mango","zeta"]'
echo "== E1 create (fake state before: $(state $REPO))"
cat > "$OUT/cr-tier.yaml" <<YAML
apiVersion: $RG/$V
kind: RepoCustomPropertyValue
metadata: {name: cpv-tier, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: probe-owner, repo: $REPO, property_name: $TIER, value: tier-1}
YAML
cat > "$OUT/cr-tags.yaml" <<YAML
apiVersion: $RG/$V
kind: RepoCustomPropertyValue
metadata: {name: cpv-tags, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: probe-owner, repo: $REPO, property_name: $TAGS, values: $TAGS_SPEC}
YAML
ctl _marker/start
"${K[@]}" apply -f "$OUT/cr-tier.yaml" -f "$OUT/cr-tags.yaml" || exit 4
end=$(( $(date +%s) + 600 )); R1=-; R2=-
while [ "$(date +%s)" -lt "$end" ]; do R1=$(rdy cpv-tier); R2=$(rdy cpv-tags); echo "[$(ts)] cpv-tier Ready=$R1 cpv-tags Ready=$R2"; [ "$R1" = True ] && [ "$R2" = True ] && break; sleep 15; done
ctl _marker/ready
for c in tier tags; do "${K[@]}" -n $NS get $CRD cpv-$c -o json > "$OUT/cr-$c.json" 2>&1; echo "  cpv-$c conditions: $(jq -r '[.status.conditions[]?|"\(.type)=\(.status)/\(.reason // "-")"]|join(" ")' "$OUT/cr-$c.json")"; done
getlog
[ -s "$FL" ] || ifail "INSTRUMENT FAILED: $FL empty"
for m in start ready; do has "\"p\": \"/_marker/$m\"" "$FL" || ifail "INSTRUMENT FAILED: marker $m missing from fake log"; done
echo "  PATCH requests between start and ready:"; win "$sel_patch | .[] | \"    \(.m) \(.p) \(.s) body=\(.body|tojson)\"" start ready
echo "  fake state: $(state $REPO)"
chk E1a "PATCHes for $TIER between start and ready" "$(npatch_of $TIER start ready)" 1
chk E1b "the $TIER PATCH body is exactly {properties:[{property_name, value}]}" "$(win "$(sel_patch_of $TIER) | .[0].body | tojson" start ready)" "$(body_of $TIER '"tier-1"')"
tier_t=$(win "$(sel_patch_of $TIER) | .[0].t" start ready); tags_t=$(win "$(sel_patch_of $TAGS) | .[0].t" start ready)
chk E1c "observe GETs before the $TIER PATCH (>= 1: absence was read from the listing)" "$(jq -sr --argjson t "${tier_t:-0}" '[.[]|select(.m=="GET" and .p=="'"$PP"'" and .t < $t)]|length > 0' "$FL")" true
chk E1d "PATCHes for $TAGS between start and ready" "$(npatch_of $TAGS start ready)" 1
chk E1e "the $TAGS PATCH body carries the values in the spec order (unsorted)" "$(win "$(sel_patch_of $TAGS) | .[0].body | tojson" start ready)" "$(body_of $TAGS "$TAGS_SPEC")"
chk E1f "observe GETs before the $TAGS PATCH (>= 1)" "$(jq -sr --argjson t "${tags_t:-0}" '[.[]|select(.m=="GET" and .p=="'"$PP"'" and .t < $t)]|length > 0' "$FL")" true
chk E1g "both CRs Ready" "$R1/$R2" True/True
ctl _marker/e1ctl
cmp=$(jq -sr '[.[]|select(.p=="'"$PP"'")] as $x | ([$x[]|select(.m=="PATCH" and .body.properties[0].property_name=="'"$TAGS"'")][0]) as $put | ([$x[]|select(.m=="GET" and .t > $put.t)][0]) as $get |
  ($put.body.properties[0].value) as $sent | ([$get.resp[]|select(.property_name=="'"$TAGS"'")][0].value) as $ret |
  "sent=\($sent|tojson) returned=\($ret|tojson) positional_equal=\($sent == $ret) set_equal=\(($sent|sort) == ($ret|sort))"' "$FL")
echo "  E1h detail: $cmp"
chk E1h "CONTROL: the vendor order differs from the sent order but is the same set" "$(sed 's/^.* positional_equal=/positional_equal=/' <<<"$cmp")" "positional_equal=false set_equal=true"

echo "== E2 convergence, 660 s window, no edits"
ctl _marker/e2start; sleep 660; ctl _marker/e2end
R1=$(rdy cpv-tier); R2=$(rdy cpv-tags); getlog
echo "  PATCHes/GETs in the window: $(npatch e2start e2end) / $(nget e2start e2end); fake state: $(state $REPO)"
chk E2a "PATCHes in the 660 s window after Ready (the vendor sorts the tags, the spec does not)" "$(npatch e2start e2end)" 0
ex "E2b observe GETs in the window ($(nget e2start e2end), want >= 3: the denominator, one per 3-minute resync per CR)" "$(geq2 "$(nget e2start e2end)" 3)"
chk E2c "both CRs Ready at the end of the window" "$R1/$R2" True/True

echo "== E3 out-of-band changes of $TIER"
ctl _marker/e3start; ctl "_oob/set/$REPO/$TIER/tier-9"
echo "  after the out-of-band change: $(pval $TIER)"
Y=$(wait_val $TIER '"tier-1"' 420); RR=$(wait_ready cpv-tier 420); ctl _marker/e3end; getlog
echo "  restored=$Y; Ready=$RR; PATCHes in e3: $(npatch e3start e3end); last body: $(lastbody e3start e3end)"
chk E3a "tier-1 is restored on the fake within 420 s of the out-of-band change" "$Y" yes
chk E3b "PATCHes in the window for $TIER / in all (one, carrying tier-1: $(lastbody e3start e3end))" "$(npatch_of $TIER e3start e3end)/$(npatch e3start e3end)/$(lastbody e3start e3end)" "1/1/$(body_of $TIER '"tier-1"')"
chk E3c "cpv-tier Ready=True after the restore (waited for it, up to 420 s, inside the window)" "$RR" True
ctl _marker/e3ustart; ctl "_oob/unset/$REPO/$TIER"
echo "  after the out-of-band unset: $(state $REPO)"
Y=$(wait_val $TIER '"tier-1"' 420); RR=$(wait_ready cpv-tier 420); ctl _marker/e3uend; getlog
echo "  restored=$Y; Ready=$RR; PATCHes in e3u: $(npatch e3ustart e3uend); last body: $(lastbody e3ustart e3uend)"
chk E3d "tier-1 is restored within 420 s of the out-of-band unset (the listing omitted the property)" "$Y" yes
chk E3e "PATCHes in the window for $TIER / in all (one, carrying tier-1: $(lastbody e3ustart e3uend))" "$(npatch_of $TIER e3ustart e3uend)/$(npatch e3ustart e3uend)/$(lastbody e3ustart e3uend)" "1/1/$(body_of $TIER '"tier-1"')"
chk E3f "cpv-tier Ready=True after the restore (waited for it, up to 420 s, inside the window)" "$RR" True
echo "== E3 hold 380 s"
ctl _marker/h1start; sleep 380; ctl _marker/h1end; getlog
chk E3g "PATCHes in the 380 s hold after both restores" "$(npatch h1start h1end)" 0
ex "E3h GETs in the hold ($(nget h1start h1end), want >= 2)" "$(geq2 "$(nget h1start h1end)" 2)"

echo "== E4 spec edit"
ctl _marker/e4start
"${K[@]}" -n $NS patch $CRD cpv-tier --type merge -p '{"spec":{"value":"tier-2"}}' >/dev/null || ifail "INSTRUMENT FAILED: E4 patch failed"
Y=$(wait_val $TIER '"tier-2"' 420); ctl _marker/e4end; getlog
echo "  fake holds tier-2=$Y: $(pval $TIER); PATCHes in e4: $(npatch e4start e4end)"
chk E4a "the fake holds the new value within 420 s" "$Y" yes
chk E4b "PATCHes in the window for $TIER / in all, and the body (the new value)" "$(npatch_of $TIER e4start e4end)/$(npatch e4start e4end)/$(lastbody e4start e4end)" "1/1/$(body_of $TIER '"tier-2"')"
ctl _marker/h2start; sleep 380; ctl _marker/h2end; getlog
chk E4c "PATCHes in the 380 s hold after the edit ($(nget h2start h2end) GETs, want >= 2)" "$(npatch h2start h2end)/$(geq2 "$(nget h2start h2end)" 2)" 0/PASS

echo "== E5 out-of-band edit of a property no CR owns ($OTHER)"
ctl _marker/e5start; ctl "_oob/set/$REPO/$OTHER/oob-value"
echo "  after the out-of-band set: $(state $REPO)"
sleep 400; ctl _marker/e5end; getlog
echo "  PATCHes/GETs in the window: $(npatch e5start e5end) / $(nget e5start e5end); fake state: $(state $REPO)"
chk E5a "PATCHes in the 400 s window (the controller does not touch a property it does not own)" "$(npatch e5start e5end)" 0
ex "E5b GETs in the window ($(nget e5start e5end), want >= 2)" "$(geq2 "$(nget e5start e5end)" 2)"
chk E5c "$OTHER still holds the out-of-band value on the fake" "$(pval $OTHER)" '"oob-value"'

echo "== E6 delete of cpv-tier"
TAGS_BEFORE=$(pval $TAGS)
ctl _marker/e6start
"${K[@]}" -n $NS delete $CRD cpv-tier --wait=false >/dev/null || ifail "INSTRUMENT FAILED: E6 delete failed"
gone=no; end=$(( $(date +%s) + 300 ))
while [ "$(date +%s)" -lt "$end" ]; do
  if "${K[@]}" -n $NS get $CRD cpv-tier >/dev/null 2>"$OUT/.err"; then :; elif has NotFound "$OUT/.err"; then gone=yes; break; else echo "  get error (not counted as gone): $(cat "$OUT/.err")"; fi
  sleep 10; done
ctl _marker/e6end; getlog
echo "  gone=$gone; PATCHes in e6: $(npatch e6start e6end); fake state: $(state $REPO)"
chk E6a "the CR is gone within 300 s of the delete" "$gone" yes
chk E6b "PATCHes in the window, and the body (value null, that property only)" "$(npatch e6start e6end)/$(lastbody e6start e6end)" '1/{"properties":[{"property_name":"service-tier","value":null}]}'
chk E6c "$TIER is unset on the fake" "$(pval $TIER)" null
chk E6d "$OTHER on the fake is untouched" "$(pval $OTHER)" '"oob-value"'
chk E6e "$TAGS on the fake is untouched (the other CR's value)" "$(pval $TAGS)" "$TAGS_BEFORE"
echo "---- info: UNHANDLED 404s $(/usr/bin/grep -c UNHANDLED "$FL"); PATCHes $(jq -sr '[.[]|select(.m=="PATCH")]|length' "$FL"); GETs $(jq -sr '[.[]|select(.m=="GET" and .p=="'"$PP"'")]|length' "$FL"); non-2xx on the properties path $(jq -sr '[.[]|select(.p=="'"$PP"'" and .s >= 300)]|length' "$FL")"
echo "outputs in $OUT"

# ---- verdict: every EXPECT line must be PASS and no instrument may have failed
nexp=$(/usr/bin/grep -c '' "$OUT/expect.txt" 2>/dev/null || true); npass=$(/usr/bin/grep -c ': PASS$' "$OUT/expect.txt" 2>/dev/null || true)
nins=$(/usr/bin/grep -c '' "$OUT/instrument-failed.txt" 2>/dev/null || true)
nexp=${nexp:-0}; npass=${npass:-0}; nins=${nins:-0}
if [ "$nexp" -gt 0 ] && [ "$npass" = "$nexp" ] && [ "$nins" = 0 ]; then echo "RESULT: $npass/$nexp expectations pass"; exit 0; fi
echo "RESULT: $npass/$nexp expectations pass (SOME FAILED, see above; instrument failures=$nins)"; exit 1

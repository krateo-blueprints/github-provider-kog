#!/usr/bin/env bash
# topics: RepoTopics, the whole topic set of one repository, on a kind cluster (the caller's) + a FAKE GitHub (fake.py, run as a pod).
# No real GitHub, no real credential: the Secret holds the literal dummy-not-a-credential. The chart is rendered from the checkout
# (--root) with kinds={RepoTopics}, githubBaseUrl pointing at the fake.
#
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
# Exit 0 only if every expectation passes; output ends with a RESULT line. Typical runtime about 50 minutes.
#
# WHAT IT PROVES. GitHub chooses the order of the topic names it returns (neither the PUT order nor always alphabetical), and one PUT
# replaces the whole set. A kind that compared `names` positionally would see drift on every resync and PUT again for ever
# (oasgen-provider#617). The asset declares `names` with uniqueItems on scalar items, which oasgen reads from the update verb's body
# (SetTypedArrayPaths) and compares as a set. The fake returns the names REVERSE-SORTED whatever order it was sent, lowercases and
# de-duplicates like GitHub, and answers 200 {"names":[]} for a repository with no topics (never 404).
#
# The CR (repo kog-topics-a) names [mango, alpha, zulu, beta, kilo]; the fake answers [zulu, mango, kilo, beta, alpha]. Requests are
# counted from the fake's own log (JSON lines), between markers the run writes with GET /_marker/<name>.
#
# EXPECTATIONS (each prints an EXPECT line with what it got and what it wanted)
#  E0a-d  the generated CRD: spec.names has x-kubernetes-list-type set, minItems 1, maxItems 20, items.pattern as in the asset, and no
#         uniqueItems key (a structural schema refuses it). Printed verbatim.
#  E6a-f  admission, `kubectl create --dry-run=server`: refused with the validation error text: uppercase (Beta-Upper), an underscore,
#         21 items, a 51-character name, a duplicate, an empty list. Controls (rc 0): a valid CR, a 50-character name, 20 items, a
#         leading digit. A refusal counts only when the output says `is invalid` and names the rule, so a broken cluster is not a pass.
#  E1a    create: exactly 1 PUT between `start` and `ready`, and Ready=True; E1b the PUT body is exactly {"names": <the spec order>}
#         and the fake held no topics before it; E1c at least 1 observe GET came before the PUT (absence read from the empty list).
#  E1d    CONTROL for E2: the first GET after the PUT returned the names in a DIFFERENT order from the PUT (positional_equal=false) and
#         the same set (set_equal=true). A positional comparison would call that drift.
#  E2a    convergence: 0 PUTs in a 660 s window after Ready; E2b the window holds at least 3 observe GETs (the denominator: the controller was
#         looking, once per 3-minute resync); E2c Ready is still True at the end.
#  E3a-b  out-of-band removal of one topic (zulu): the set is restored on the fake within 420 s, by exactly 1 PUT carrying the whole set.
#  E3c-d  out-of-band clear (the repository has no topics: 200 {"names":[]}): restored within 420 s, by exactly 1 PUT (absence via the
#         notFoundBody on the empty list).
#  E3e-f  a 400 s hold afterwards: 0 PUTs, at least 2 GETs.
#  E4a-c  a spec edit to [pear, alpha, kilo]: the fake holds exactly that set within 420 s, by exactly 1 PUT whose body is that list; then a
#         380 s hold with 0 PUTs and at least 2 GETs.
#  E5a-d  delete: the CR is gone within 300 s, by exactly 1 PUT with body {"names":[]} (the clearing PUT), the fake holds no topics, and
#         there was no DELETE request.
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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/topics}"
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
"${H[@]}" install github-provider-kog "$W/cb" -n $NS --set 'kinds={RepoTopics}' --set githubBaseUrl=$FAKEURL --wait --timeout 10m >"$OUT/helm-install.log" 2>&1; rc=$?
echo "[$(ts)] helm install exit $rc"; [ $rc = 0 ] || { cat "$OUT/helm-install.log"; exit 4; }
s=; for i in $(seq 1 45); do s=$("${K[@]}" -n $NS get restdefinition github-provider-kog-repotopics -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null); [ "$s" = True ] && break; sleep 20; done
echo "[$(ts)] RD repotopics Ready=$s"; [ "$s" = True ] || exit 4
"${K[@]}" -n $NS rollout status deploy/github-provider-kog-repotopics-controller --timeout=5m >/dev/null || exit 4
"${K[@]}" -n $NS get restdefinition github-provider-kog-repotopics -o yaml > "$OUT/rd-repotopics.yaml" 2>&1
RG=$("${K[@]}" -n $NS get restdefinition github-provider-kog-repotopics -o jsonpath='{.spec.resourceGroup}'); [ -n "$RG" ] || { ifail "INSTRUMENT FAILED: no resourceGroup on the RepoTopics RD"; exit 4; }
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
CRD=repotopics.github.krateo.io
"${K[@]}" get crd $CRD -o json > "$OUT/crd.json" 2>&1
V=$(jq -r '.spec.versions[0].name' "$OUT/crd.json")
{ [ -s "$OUT/crd.json" ] && [ "$V" != null ]; } || ifail "INSTRUMENT FAILED: CRD capture empty"
echo "== E0 the generated CRD"
SPN='.spec.versions[0].schema.openAPIV3Schema.properties.spec.properties.names'
jq -c "$SPN" "$OUT/crd.json" > "$OUT/e0-names.json"
echo "  spec.names (verbatim): $(cat "$OUT/e0-names.json")"
chk E0a "names has x-kubernetes-list-type" "$(jq -r "$SPN[\"x-kubernetes-list-type\"] // \"ABSENT\"" "$OUT/crd.json")" set
chk E0b "names minItems/maxItems" "$(jq -r "\"\($SPN.minItems // \"ABSENT\")/\($SPN.maxItems // \"ABSENT\")\"" "$OUT/crd.json")" 1/20
chk E0c "names items.pattern" "$(jq -r "$SPN.items.pattern // \"ABSENT\"" "$OUT/crd.json")" '^[a-z0-9][a-z0-9-]{0,49}$'
chk E0d "names has no uniqueItems key" "$(jq -r "$SPN | has(\"uniqueItems\")" "$OUT/crd.json")" false

# ---- E6 admission (server-side dry run). One manifest per case so each is attributable.
echo "== E6 admission"
mk(){ cat > "$OUT/adm-$1.yaml" <<YAML
apiVersion: $RG/$V
kind: RepoTopics
metadata: {name: adm-$1, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: probe-owner, repo: kog-topics-adm, names: $2}
YAML
}
L51=$(python3 -I -c 'print("a"*51)'); L50=$(python3 -I -c 'print("a"*50)')
N21=$(python3 -I -c 'import json; print(json.dumps(["t%d" % i for i in range(21)]))'); N20=$(python3 -I -c 'import json; print(json.dumps(["t%d" % i for i in range(20)]))')
mk upper '["Beta-Upper"]'; mk underscore '["a_b"]'; mk n21 "$N21"; mk l51 "[\"$L51\"]"; mk dup '["dup","dup","solo"]'; mk empty '[]'
mk valid '["alpha","beta"]'; mk l50 "[\"$L50\"]"; mk n20 "$N20"; mk digit '["1st"]'
dry(){ "${K[@]}" create --dry-run=server -f "$OUT/adm-$1.yaml" > "$OUT/adm-$1.out" 2>&1; echo $?; }
refused(){ # id case want-text
  local rc; rc=$(dry "$2"); local o; o=$(tr '\n' ' ' < "$OUT/adm-$2.out")
  echo "  dry-run $2 rc=$rc: $(printf '%s' "$o" | cut -c1-260)"
  local ok=0; [ "$rc" != 0 ] && has -F 'is invalid' "$OUT/adm-$2.out" && has -F -- "$3" "$OUT/adm-$2.out" && ok=1
  ex "$1 $2 is refused by validation, the message names '$3' (rc $rc)" $([ $ok = 1 ] && echo PASS || echo FAIL); }
refused E6a upper "should match"
refused E6b underscore "should match"
refused E6c n21 "must have at most 20 items"
refused E6d l51 "should match"
refused E6e dup "Duplicate value"
refused E6f empty "should have at least 1 items"
for c in valid l50 n20 digit; do rc=$(dry $c); echo "  dry-run control $c rc=$rc: $(tr '\n' ' ' < "$OUT/adm-$c.out" | cut -c1-200)"; chk E6-control "$c is admitted (dry-run rc)" "$rc" 0; done

# ---- the log helpers. The fake logs one JSON object per line; a window is the slice between two markers.
FL="$OUT/fake.log"
getlog(){ "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$FL" 2>&1; }
# win <jq filter on the sliced array> <from marker> <to marker>; prints MISSING when a marker is not in the log
win(){ jq -sr --arg a "$2" --arg b "$3" '(map(.p) | index("/_marker/"+$a)) as $i | (map(.p) | index("/_marker/"+$b)) as $j |
  if $i == null or $j == null then "MISSING" else (.[$i:$j] | '"$1"') end' "$FL"; }
REPO=kog-topics-a; TP="/repos/probe-owner/$REPO/topics"
sel_put='map(select(.m == "PUT" and .p == "'"$TP"'"))'; sel_get='map(select(.m == "GET" and .p == "'"$TP"'"))'
nput(){ win "$sel_put | length" "$1" "$2"; }
nget(){ win "$sel_get | length" "$1" "$2"; }
lastput(){ win "$sel_put | last | .body.names | tostring" "$1" "$2"; }
setof(){ jq -c 'sort' <<<"$1" 2>/dev/null; }
rdy(){ "${K[@]}" -n $NS get $CRD "$1" -o json 2>/dev/null | jq -r '[.status.conditions[]?|select(.type=="Ready")][0].status // "-"'; }
wait_state(){ # <repo> <want sorted JSON> <seconds>; echoes yes|no
  local end=$(( $(date +%s) + $3 )) got
  while [ "$(date +%s)" -lt "$end" ]; do got=$(setof "$(state "$1")"); [ "$got" = "$2" ] && { echo yes; return; }; sleep 10; done; echo no; }

SPEC='["mango","alpha","zulu","beta","kilo"]'; SPEC_SORTED=$(setof "$SPEC")
echo "== E1 create"
echo "  fake state before create: $(state $REPO)"; BEFORE=$(state $REPO)
cat > "$OUT/cr-main.yaml" <<YAML
apiVersion: $RG/$V
kind: RepoTopics
metadata: {name: topics-main, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: probe-owner, repo: $REPO, names: $SPEC}
YAML
ctl _marker/start
"${K[@]}" apply -f "$OUT/cr-main.yaml" || exit 4
end=$(( $(date +%s) + 600 )); R=-
while [ "$(date +%s)" -lt "$end" ]; do R=$(rdy topics-main); echo "[$(ts)] topics-main Ready=$R"; [ "$R" = True ] && break; sleep 15; done
ctl _marker/ready
"${K[@]}" -n $NS get $CRD topics-main -o json > "$OUT/cr-main.json" 2>&1
echo "  conditions: $(jq -r '[.status.conditions[]?|"\(.type)=\(.status)/\(.reason // "-")"]|join(" ")' "$OUT/cr-main.json"); status.names=$(jq -c '.status.names // "-"' "$OUT/cr-main.json")"
getlog
[ -s "$FL" ] || ifail "INSTRUMENT FAILED: $FL empty"
for m in start ready; do has "\"p\": \"/_marker/$m\"" "$FL" || ifail "INSTRUMENT FAILED: marker $m missing from fake log"; done
echo "  PUT requests between start and ready:"; win "$sel_put | .[] | \"    \(.m) \(.p) \(.s) body=\(.body|tojson) resp=\(.resp|tojson)\"" start ready
chk E1a "PUTs between start and ready, with Ready=$R" "$(nput start ready)/$R" 1/True
chk E1b "the PUT body is exactly {names: the spec order}, and the fake held no topics before it" "$(win "$sel_put | .[0].body | tojson" start ready)/$BEFORE" "{\"names\":$SPEC}/[]"
first_put_t=$(win "$sel_put | .[0].t" start ready)
chk E1c "observe GETs before the first PUT (>= 1: absence was read from the empty list)" "$(jq -sr --argjson t "${first_put_t:-0}" '[.[]|select(.m=="GET" and .p=="'"$TP"'" and .t < $t)]|length > 0' "$FL")" true
ctl _marker/e1ctl
cmp=$(jq -sr '[.[]|select(.p=="'"$TP"'")] as $x | ([$x[]|select(.m=="PUT")][0]) as $put | ([$x[]|select(.m=="GET" and .t > $put.t)][0]) as $get |
  "sent=\($put.body.names|tojson) returned=\($get.resp.names|tojson) positional_equal=\($put.body.names == $get.resp.names) set_equal=\(($put.body.names|sort) == ($get.resp.names|sort))"' "$FL")
echo "  E1d detail: $cmp"
chk E1d "CONTROL: the vendor order differs from the PUT order but is the same set" "$(sed 's/^.* positional_equal=/positional_equal=/' <<<"$cmp")" "positional_equal=false set_equal=true"

echo "== E2 convergence, 660 s window, no edits"
ctl _marker/e2start; sleep 660; ctl _marker/e2end
R2=$(rdy topics-main); getlog
echo "  PUTs/GETs in the window: $(nput e2start e2end) / $(nget e2start e2end); fake state: $(state $REPO)"
chk E2a "PUTs in the 660 s window after Ready (the vendor order differs from the spec order)" "$(nput e2start e2end)" 0
ex "E2b observe GETs in the window ($(nget e2start e2end), want >= 3: the denominator, one per 3-minute resync)" $([ "$(nget e2start e2end)" != MISSING ] && [ "$(nget e2start e2end)" -ge 3 ] && echo PASS || echo FAIL)
chk E2c "Ready at the end of the window" "$R2" True

echo "== E3 out-of-band changes"
ctl _marker/e3start; ctl _oob/remove/$REPO/zulu
echo "  after removing zulu out of band: $(state $REPO)"
Y=$(wait_state $REPO "$SPEC_SORTED" 420); ctl _marker/e3end; getlog
echo "  restored=$Y; PUTs in e3: $(nput e3start e3end)"; lastput e3start e3end
chk E3a "the set is restored on the fake within 420 s of removing one topic" "$Y" yes
chk E3b "PUTs in the window (one, carrying the whole set: $(lastput e3start e3end))" "$(nput e3start e3end)/$(setof "$(lastput e3start e3end)")" "1/$SPEC_SORTED"
ctl _marker/e3cstart; ctl _oob/clear/$REPO
echo "  after clearing out of band: $(state $REPO)"
Y=$(wait_state $REPO "$SPEC_SORTED" 420); ctl _marker/e3cend; getlog
echo "  restored=$Y; PUTs in e3c: $(nput e3cstart e3cend)"
chk E3c "the set is restored within 420 s of clearing every topic (GET answers 200 with names [])" "$Y" yes
chk E3d "PUTs in the window (one, carrying the whole set: $(lastput e3cstart e3cend))" "$(nput e3cstart e3cend)/$(setof "$(lastput e3cstart e3cend)")" "1/$SPEC_SORTED"
echo "== E3 hold 400 s"
ctl _marker/h1start; sleep 400; ctl _marker/h1end; getlog
chk E3e "PUTs in the 400 s hold after both restores" "$(nput h1start h1end)" 0
ex "E3f GETs in the hold ($(nget h1start h1end), want >= 2)" $([ "$(nget h1start h1end)" != MISSING ] && [ "$(nget h1start h1end)" -ge 2 ] && echo PASS || echo FAIL)

echo "== E4 spec edit"
EDIT='["pear","alpha","kilo"]'; EDIT_SORTED=$(setof "$EDIT")
ctl _marker/e4start
"${K[@]}" -n $NS patch $CRD topics-main --type merge -p "{\"spec\":{\"names\":$EDIT}}" >/dev/null || ifail "INSTRUMENT FAILED: E4 patch failed"
Y=$(wait_state $REPO "$EDIT_SORTED" 420); ctl _marker/e4end; getlog
echo "  fake holds the new set=$Y: $(state $REPO); PUTs in e4: $(nput e4start e4end)"
chk E4a "the fake holds exactly the new set within 420 s" "$Y" yes
chk E4b "PUTs in the window, and the body (the new list as written)" "$(nput e4start e4end)/$(lastput e4start e4end)" "1/$EDIT"
ctl _marker/h2start; sleep 380; ctl _marker/h2end; getlog
chk E4c "PUTs in the 380 s hold after the edit ($(nget h2start h2end) GETs, want >= 2)" "$(nput h2start h2end)/$([ "$(nget h2start h2end)" != MISSING ] && [ "$(nget h2start h2end)" -ge 2 ] && echo ok || echo few)" 0/ok

echo "== E5 delete"
ctl _marker/e5start
"${K[@]}" -n $NS delete $CRD topics-main --wait=false >/dev/null || ifail "INSTRUMENT FAILED: E5 delete failed"
gone=no; end=$(( $(date +%s) + 300 ))
while [ "$(date +%s)" -lt "$end" ]; do
  if "${K[@]}" -n $NS get $CRD topics-main >/dev/null 2>"$OUT/.err"; then :; elif has NotFound "$OUT/.err"; then gone=yes; break; else echo "  get error (not counted as gone): $(cat "$OUT/.err")"; fi
  sleep 10; done
ctl _marker/e5end; getlog
echo "  gone=$gone; PUTs in e5: $(nput e5start e5end); fake state: $(state $REPO)"
chk E5a "the CR is gone within 300 s of the delete" "$gone" yes
chk E5b "PUTs in the window, and the body (the clearing PUT)" "$(nput e5start e5end)/$(win "$sel_put | last | .body | tojson" e5start e5end)" '1/{"names":[]}'
chk E5c "the fake holds no topics" "$(state $REPO)" '[]'
chk E5d "DELETE requests in the whole log (GitHub has none)" "$(jq -sr '[.[]|select(.m=="DELETE")]|length' "$FL")" 0
echo "---- info: UNHANDLED 404s $(/usr/bin/grep -c UNHANDLED "$FL"); PUTs $(jq -sr '[.[]|select(.m=="PUT")]|length' "$FL"); GETs $(jq -sr '[.[]|select(.m=="GET" and .p=="'"$TP"'")]|length' "$FL")"
echo "outputs in $OUT"

# ---- verdict: every EXPECT line must be PASS and no instrument may have failed
nexp=$(/usr/bin/grep -c '' "$OUT/expect.txt" 2>/dev/null || true); npass=$(/usr/bin/grep -c ': PASS$' "$OUT/expect.txt" 2>/dev/null || true)
nins=$(/usr/bin/grep -c '' "$OUT/instrument-failed.txt" 2>/dev/null || true)
nexp=${nexp:-0}; npass=${npass:-0}; nins=${nins:-0}
if [ "$nexp" -gt 0 ] && [ "$npass" = "$nexp" ] && [ "$nins" = 0 ]; then echo "RESULT: $npass/$nexp expectations pass"; exit 0; fi
echo "RESULT: $npass/$nexp expectations pass (SOME FAILED, see above; instrument failures=$nins)"; exit 1

#!/usr/bin/env bash
# ifv: Issue issue_field_values (a create-time-only field whose items carry a oneOf `value`) on a kind cluster (the caller's) + a
# FAKE GitHub (fake.py, run as a pod). No real GitHub, no real credential: the Secret holds the literal dummy-not-a-credential.
# The chart is rendered from the checkout (--root) with kinds={Issue}, githubBaseUrl pointing at the fake.
#
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
# Exit 0 only if every expectation passes (16 EXPECT lines); output ends with a RESULT line.
#
# Each CR has its OWN repo so every request is attributable by its PATH. The fake chooses the shape of the issue_field_values it
# returns on GET/POST/PATCH from the repo NAME (see fake.py): gh (GitHub's documented RESPONSE shape [{issue_field_id,
# issue_field_name, node_id, data_type, value, ...}], which differs from the request shape [{field_id, value}]), omit (the key is
# absent from the response) and echo (the request shape echoed verbatim; control). CRs: ifv-str (gh, "High"), ifv-num (gh, 3),
# ifv-arr (gh, ["a","b"]), ifv-omit (omit), ifv-echo (echo); field_id 1 everywhere. issue_field_values is in the POST body only
# (create-time only), not in the PATCH body, and Issue's compareScope is `updatable`, so no response shape may cause drift or a PATCH.
#
# EXPECTATIONS
#  F0a/F0b the generated CRD schema for spec.issue_field_values[].value is recorded verbatim; it must have
#          x-kubernetes-preserve-unknown-fields true and no `type`. Whether a `description` is carried is printed, not judged.
#  F1a/b/c the apiserver ACCEPTS CRs with value "High", 3 and ["a","b"]: server-side dry run (rc 0) and a real create (rc 0).
#  F2a/b/c RECORDED, not judged (admit or refuse are both fine): an object {"x":1}, a boolean true and null; the dry-run result and
#          the exact error text are printed. F2d: if the object CR was admitted it is created for real, and the body bytes the
#          controller sends are printed; the fake answers 422 as GitHub would. A dry-run rc=1 "REFUSED" arm is not a failure.
#  F3a/b/c/d the FIRST create body the fake received for ifv-str / ifv-num / ifv-arr carries issue_field_values[0].value with its
#          JSON type preserved (string as a string, 3 as the number 3, not "3" or 3.0, the array as an array), and exactly one
#          POST per CR. The exact bytes are printed.
#  F4a     after Ready, ifv-str's value is edited to "Low" (outside the update body): ZERO PATCHes carry issue_field_values from
#          the edit to the end of the revert; whatever PATCHes do happen are printed.
#  F4b     (oasgen >= 1.8.1) within 400 s Ready goes False with reason SpecChangeOutsideCompareScope and a message containing
#          "spec.issue_field_values is outside this kind's compareScope, so the change is never compared"; the full message is
#          recorded (f4b-message.txt). The fullSpec variant of the message is printed as a FINDING, anything else as
#          UNEXPECTED MESSAGE; neither passes.
#  F4d     persistence: once F4b is seen, the edit is held >= 420 s (two 3-minute resyncs), polling every 15 s; in EVERY poll
#          Ready must stay False with the same reason, and 0 PATCHes may carry issue_field_values before the revert.
#  F4c     after patching the value back to "High", Ready returns True within 400 s (accepted only once observedGeneration equals
#          generation, or after 45 s if oasgen reports none; the path used is printed).
#          The same edit/revert on ifv-omit and ifv-echo is INFO.
#  F5-gh/omit/echo no repeated PATCHes: over a 420 s window with no edits, 0 PATCHes on each issue, in all three modes.
#          INFO F0b: PATCHes per issue between creation and the F4 edit (a drift loop shows up there first).
# The Configuration kind is discovered from the cluster: exactly one CRD in the RestDefinition's resourceGroup whose kind ends in
# "Configuration" must exist, otherwise the run stops (exit 4). Typical runtime about 35 min.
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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ifv}"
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
ctl(){ fx wget -q -T 5 -O /dev/null "http://127.0.0.1:8080/$1" 2>/dev/null || echo "[$(ts)] !!! FAKE UNRESPONSIVE at $1: counts after this are NOT valid"; }
ctl _marker/probe; "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake-marker.log" 2>&1
has ' /_marker/probe 200 ' "$OUT/fake-marker.log" || { ifail "INSTRUMENT FAILED: marker not in fake log"; exit 4; }
echo "[$(ts)] fake up, marker probe present"
"${K[@]}" -n $NS create secret generic gh-token --from-literal=token=dummy-not-a-credential >/dev/null || exit 4
"${H[@]}" install github-provider-kog "$W/cb" -n $NS --set 'kinds={Issue}' --set githubBaseUrl=$FAKEURL --wait --timeout 10m >"$OUT/helm-install.log" 2>&1; rc=$?
echo "[$(ts)] helm install exit $rc"; [ $rc = 0 ] || { cat "$OUT/helm-install.log"; exit 4; }
s=; for i in $(seq 1 45); do s=$("${K[@]}" -n $NS get restdefinition github-provider-kog-issue -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null); [ "$s" = True ] && break; sleep 20; done
echo "[$(ts)] RD issue Ready=$s"; [ "$s" = True ] || exit 4
"${K[@]}" -n $NS rollout status deploy/github-provider-kog-issue-controller --timeout=5m >/dev/null || exit 4
"${K[@]}" -n $NS get restdefinition github-provider-kog-issue -o yaml > "$OUT/rd-issue.yaml" 2>&1
RG=$("${K[@]}" -n $NS get restdefinition github-provider-kog-issue -o jsonpath='{.spec.resourceGroup}'); [ -n "$RG" ] || { ifail "INSTRUMENT FAILED: no resourceGroup on the Issue RD"; exit 4; }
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
CRD=issues.github.krateo.io
"${K[@]}" get crd $CRD -o json > "$OUT/crd.json" 2>&1
V=$(jq -r '.spec.versions[0].name' "$OUT/crd.json")
echo "== F0"; { [ -s "$OUT/crd.json" ] && [ "$V" != null ]; } || ifail "INSTRUMENT FAILED: CRD capture empty"
SP='.spec.versions[0].schema.openAPIV3Schema.properties.spec.properties'
jq -c "$SP.issue_field_values" "$OUT/crd.json" > "$OUT/f0-issue_field_values.json"
jq -c "$SP.issue_field_values.items.properties.value" "$OUT/crd.json" > "$OUT/f0-value.json"
echo "  spec.issue_field_values (verbatim): $(cat "$OUT/f0-issue_field_values.json")"
echo "  spec.issue_field_values.items.properties.value (verbatim): $(cat "$OUT/f0-value.json")"
echo "  description on issue_field_values: $(jq -r "$SP.issue_field_values | has(\"description\")" "$OUT/crd.json"); on items.value: $(jq -r "$SP.issue_field_values.items.properties.value | has(\"description\")" "$OUT/crd.json") (expected absent on 1.8.2, #1092)"
chk F0a "value has x-kubernetes-preserve-unknown-fields true" "$(jq -c "$SP.issue_field_values.items.properties.value[\"x-kubernetes-preserve-unknown-fields\"] // \"ABSENT\"" "$OUT/crd.json")" true
chk F0b "value has no type" "$(jq -c "$SP.issue_field_values.items.properties.value | has(\"type\")" "$OUT/crd.json")" false
# manifests: one CR per file so dry-run and real create are attributable. $1 name, $2 repo, $3 value as JSON
mk(){ cat > "$OUT/cr-$1.yaml" <<YAML
apiVersion: github.krateo.io/$V
kind: Issue
metadata: {name: $1, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: probe-owner, repo: $2, title: $1, issue_field_values: [{field_id: 1, value: $3}]}
YAML
}
mk ifv-str ifv-gh-str '"High"'; mk ifv-num ifv-gh-num 3; mk ifv-arr ifv-gh-arr '["a","b"]'
mk ifv-omit ifv-omit-str '"High"'; mk ifv-echo ifv-echo-str '"High"'; mk ifv-obj ifv-gh-obj '{"x": 1}'; mk ifv-true ifv-gh-true true; mk ifv-null ifv-gh-null null
echo "== F1 / F2 dry-run (server-side)"
for n in ifv-str ifv-num ifv-arr ifv-obj ifv-true ifv-null; do "${K[@]}" apply --dry-run=server -f "$OUT/cr-$n.yaml" > "$OUT/dry-$n.out" 2>&1; printf -v "DR_${n#ifv-}" %s $?; v=DR_${n#ifv-}
  echo "  dry-run $n rc=${!v}: $(tr '\n' ' ' < "$OUT/dry-$n.out" | cut -c1-300)"; done
ctl _marker/start
echo "== F1 real create"
for n in ifv-str ifv-num ifv-arr ifv-omit ifv-echo; do "${K[@]}" apply -f "$OUT/cr-$n.yaml" > "$OUT/create-$n.out" 2>&1; printf -v "RC_${n#ifv-}" %s $?; v=RC_${n#ifv-}
  echo "  create $n rc=${!v}: $(tr '\n' ' ' < "$OUT/create-$n.out" | cut -c1-300)"; done
rdy(){ "${K[@]}" -n $NS get $CRD "$1" -o json 2>/dev/null | jq -r '[.status.conditions[]?|select(.type=="Ready")][0].status // "-"'; }
snap(){ "${K[@]}" -n $NS get $CRD "$1" -o json 2>/dev/null | jq -r --arg t "$(ts)" --arg n "$1" '[.status.conditions[]?|select(.type=="Ready")][0] as $r | "[\($t)] \($n) gen=\(.metadata.generation) obsGen=\(.status.observedGeneration // "-") number=\(.status.number // "-") Ready=\($r.status // "-") reason=\($r.reason // "-") msg=\(($r.message // "-")[0:160])"'; }
CRS="ifv-str ifv-num ifv-arr ifv-omit ifv-echo"
end=$(( $(date +%s) + 600 )); allr=no
while [ "$(date +%s)" -lt $end ]; do allr=yes; line="[$(ts)]"
  for n in $CRS; do r=$(rdy $n); line="$line $n=$r"; [ "$r" = True ] || allr=no; done; echo "$line"; [ $allr = yes ] && break; sleep 15; done
sleep 60
for n in $CRS; do "${K[@]}" -n $NS get $CRD $n -o json > "$OUT/cr-$n.json" 2>&1
  echo "  $n conditions: $(jq -r '[.status.conditions[]?|"\(.type)=\(.status)"]|join(" ")' "$OUT/cr-$n.json")  number=$(jq -r '.status.number // "-"' "$OUT/cr-$n.json")"; done
echo "== F2d real create of the object CR (only if F2a was admitted)"
if [ "$DR_obj" = 0 ]; then
  "${K[@]}" apply -f "$OUT/cr-ifv-obj.yaml" > "$OUT/create-ifv-obj.out" 2>&1; RC_obj=$?
  echo "  create ifv-obj rc=$RC_obj: $(tr '\n' ' ' < "$OUT/create-ifv-obj.out" | cut -c1-300)"
  sleep 90; snap ifv-obj | tee -a "$OUT/f2d.log"; "${K[@]}" -n $NS get $CRD ifv-obj -o json > "$OUT/cr-ifv-obj.json" 2>&1
  echo "  ifv-obj conditions: $(jq -r '[.status.conditions[]?|"\(.type)=\(.status)/\(.reason // "-")"]|join(" ")' "$OUT/cr-ifv-obj.json")"
  echo "  ifv-obj condition messages: $(jq -r '[.status.conditions[]?|.message // empty]|join(" | ")' "$OUT/cr-ifv-obj.json" | cut -c1-500)"
else RC_obj=NA; echo "  F2d N/A: object was refused at dry-run"; fi
echo "== F4 edit value -> \"Low\" on ifv-str (gh), ifv-omit, ifv-echo; then revert"
# a version-sort comparison, not a glob: a glob such as 1.8.[1-9]* would not match 1.10.x
F4OK=0; _vc=${VER%%-*}; [ "$(printf '%s\n%s\n' 1.8.1 "$_vc" | sort -V | head -1)" = 1.8.1 ] && F4OK=1
f4m(){ "${K[@]}" -n $NS patch $CRD "$1" --type merge -p "{\"spec\":{\"issue_field_values\":[{\"field_id\":1,\"value\":\"$2\"}]}}" >/dev/null || ifail "INSTRUMENT FAILED: F4 patch $1 -> $2 failed"; }
ctl _marker/f4start
for n in ifv-str ifv-omit ifv-echo; do snap $n | tee -a "$OUT/f4.log"; f4m $n Low; done
OBSG=$("${K[@]}" -n $NS get $CRD ifv-str -o jsonpath='{.status.observedGeneration}' 2>/dev/null); echo "  observedGeneration reported by oasgen on ifv-str: '${OBSG:-<absent>}'"
e4=$(( $(date +%s) + 400 )); F4_str=no
while [ "$(date +%s)" -lt $e4 ]; do for n in ifv-str ifv-omit ifv-echo; do l=$(snap $n); echo "$l" >> "$OUT/f4.log"
    [ $n = ifv-str ] && has 'Ready=False reason=SpecChangeOutsideCompareScope' <<<"$l" && F4_str=yes; done
  echo "[$(ts)] F4 poll: ifv-str Ready=False SpecChangeOutsideCompareScope seen=$F4_str"; [ $F4_str = yes ] && break; sleep 15; done
# F4b: the full message, verbatim; F4d: hold >= 420 s
F4B=NA; F4D=NA; F4D_BAD=0; : > "$OUT/f4d.log"
fullmsg(){ "${K[@]}" -n $NS get $CRD ifv-str -o json 2>/dev/null | jq -r '[.status.conditions[]?|select(.type=="Ready")][0].message // "-"'; }
if [ $F4_str = yes ]; then
  M=$(fullmsg); printf '%s\n' "$M" > "$OUT/f4b-message.txt"; echo "  F4b first seen $(ts); full Ready message (verbatim): $M"
  if has -F "spec.issue_field_values is outside this kind's compareScope, so the change is never compared" <<<"$M"; then F4B=yes
  elif has -F "neither returned by the vendor's response nor sent by this kind's update" <<<"$M"; then F4B=FINDING-fullSpec-variant; echo "  FINDING: the message is the fullSpec variant (neither returned by the vendor's response nor sent by this kind's update)"
  else F4B=UNEXPECTED-MESSAGE; echo "  UNEXPECTED MESSAGE (neither the compareScope sentence nor the fullSpec variant)"; fi
  F4D=yes; th=$(date +%s); eh=$(( th + 420 )); echo "  F4d hold from $(ts) for >= 420 s"
  while [ "$(date +%s)" -lt $eh ]; do l=$(snap ifv-str); echo "$l" >> "$OUT/f4.log"
    if ! has 'Ready=False reason=SpecChangeOutsideCompareScope' <<<"$l"; then F4D=no; F4D_BAD=$((F4D_BAD+1))
      echo "[$(ts)] DEFECT FINDING: the SpecChange condition CLEARED or changed before the revert: $l" | tee -a "$OUT/f4d.log"
      "${K[@]}" -n $NS get $CRD ifv-str -o json 2>/dev/null | jq -c '.status.conditions' | tee -a "$OUT/f4d.log"; fi
    echo "[$(ts)] F4d hold: $(cut -c1-120 <<<"$l")"; sleep 15; done
  echo "  F4d hold ended $(ts), deviating polls=$F4D_BAD"
else echo "  F4b not seen within 400 s: F4d N/A (no hold)"; fi
for n in ifv-str ifv-omit ifv-echo; do snap $n | tee -a "$OUT/f4.log"; done
ctl _marker/f4revert
for n in ifv-str ifv-omit ifv-echo; do f4m $n High; done
t4=$(date +%s); e4=$(( t4 + 400 )); R_str=no; R_omit=no; R_echo=no; P_str=-; P_omit=-; P_echo=-
# Ready=True is accepted only when status.observedGeneration == metadata.generation (path "observedGeneration"); if oasgen does not report
# observedGeneration ("-"), only after 45 s since the revert (path "45s-fallback"). The path used is printed per CR.
while [ "$(date +%s)" -lt $e4 ]; do pend=0
  for n in ifv-str ifv-omit ifv-echo; do l=$(snap $n); echo "$l" >> "$OUT/f4.log"; k=${n#ifv-}; v=R_$k
    [ "${!v}" = yes ] && continue
    g=$(sed -n 's/.* gen=\([0-9]*\) obsGen=\([0-9-]*\) .*/\1=\2/p' <<<"$l")
    if has 'Ready=True' <<<"$l" && [ "${g%=*}" = "${g#*=}" ]; then printf -v "R_$k" yes; printf -v "P_$k" observedGeneration
    elif has 'Ready=True' <<<"$l" && [ "${g#*=}" = "-" ] && [ $(( $(date +%s) - t4 )) -ge 45 ]; then printf -v "R_$k" yes; printf -v "P_$k" 45s-fallback
    else pend=1; fi; done
  echo "[$(ts)] F4 revert Ready: str=$R_str omit=$R_omit echo=$R_echo"; [ $pend = 0 ] && break; sleep 15; done
ctl _marker/f4end
echo "  F4 reasons seen (all CRs): $(/usr/bin/grep -o 'reason=[A-Za-z]*' "$OUT/f4.log" | sort | uniq -c | tr '\n' ' ')"
for n in ifv-str ifv-omit ifv-echo; do echo "  reasons for $n: $(/usr/bin/grep " $n " "$OUT/f4.log" | /usr/bin/grep -o 'reason=[A-Za-z-]*' | sort | uniq -c | tr '\n' ' ')"; done
/usr/bin/grep 'reason=SpecChange' "$OUT/f4.log" | tail -3 | sed 's/^/    /'
echo "== F5 window 420 s (2 resyncs of 3 min), no edits"
ctl _marker/f5start; sleep 420; ctl _marker/f5end
ctl _marker/end; "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake.log" 2>&1
[ -s "$OUT/fake.log" ] || ifail "INSTRUMENT FAILED: $OUT/fake.log empty"
for m in start f4start f4revert f4end f5start f5end end; do has " /_marker/$m 200 " "$OUT/fake.log" || ifail "INSTRUMENT FAILED: marker $m missing from fake log"; done
# request lines of one issue repo, optionally between two markers (awk state machine over marker lines)
req(){ awk -v r="$1" -v m="$2" -v a="$3" -v b="${4:-}" '$3 ~ /^\/_marker\// {x=substr($3,10); if(x==a)on=1; if(b!="" && x==b)on=0; next}
  (a=="" || on) && $2==m && index($3, "/repos/probe-owner/" r "/issues")==1 {print}' "$OUT/fake.log"; }
body(){ sed 's/^.* body=//'; }
echo "---- F3 first create body per CR (exact bytes)"
for p in "str ifv-gh-str" "num ifv-gh-num" "arr ifv-gh-arr"; do set -- $p
  req "$2" POST start end > "$OUT/post-$1.txt"; echo "  $1: POSTs=$(wc -l < "$OUT/post-$1.txt" | tr -d ' ')"; head -1 "$OUT/post-$1.txt" | body > "$OUT/post-$1.body"; echo "    body bytes: $(cat "$OUT/post-$1.body")"; done
[ -s "$OUT/post-str.body" ] || ifail "INSTRUMENT FAILED: no POST body captured for ifv-str"
chk F3a "string value is a JSON string" "$(jq -r '.issue_field_values[0].value|type' "$OUT/post-str.body" 2>/dev/null)/$(jq -c '.issue_field_values[0].value' "$OUT/post-str.body" 2>/dev/null)" 'string/"High"'
chk F3b "3 is a JSON number, raw bytes show 3 (not \"3\", not 3.0)" "$(jq -r '.issue_field_values[0].value|type' "$OUT/post-num.body" 2>/dev/null)/$(/usr/bin/grep -oE '"value": ?[^,}]*' "$OUT/post-num.body" | head -1 | tr -d ' ')" 'number/"value":3'
chk F3c "array value is a JSON array of the two strings" "$(jq -r '.issue_field_values[0].value|type' "$OUT/post-arr.body" 2>/dev/null)/$(jq -c '.issue_field_values[0].value' "$OUT/post-arr.body" 2>/dev/null)" 'array/["a","b"]'
chk F3d "POSTs per CR (str,num,arr)" "$(for n in str num arr; do wc -l < "$OUT/post-$n.txt" | tr -d ' '; done | tr '\n' ,)" '1,1,1,'
echo "---- F1 / F2 results"
chk F1a "string: dry-run rc / create rc" "$DR_str/$RC_str" 0/0
chk F1b "number: dry-run rc / create rc" "$DR_num/$RC_num" 0/0
chk F1c "array: dry-run rc / create rc" "$DR_arr/$RC_arr" 0/0
for p in "F2a-object obj" "F2b-true true" "F2c-null null"; do set -- $p; v=DR_$2
  echo "  $1: dry-run rc=${!v} -> $([ "${!v}" = 0 ] && echo ADMITTED || echo REFUSED); error text: $(tr '\n' ' ' < "$OUT/dry-ifv-$2.out" | cut -c1-400)"; done
echo "  F2d: create rc=$RC_obj; requests the fake saw for ifv-gh-obj (method path status body):"
awk '$3 ~ /^\/repos\/probe-owner\/ifv-gh-obj\/issues/' "$OUT/fake.log" | sed 's/^[^ ]* //' | sort | uniq -c | head -8 | sed 's/^/    /'
echo "  F2d first POST body bytes: $(req ifv-gh-obj POST start end | head -1 | body)"
echo "  F2d POST count: $(req ifv-gh-obj POST start end | wc -l | tr -d ' ')"
echo "---- F0b INFO: PATCHes per issue between creation and the F4 edit (marker start .. f4start)"
for p in "ifv-str ifv-gh-str" "ifv-omit ifv-omit-str" "ifv-echo ifv-echo-str"; do set -- $p; echo "  $1: $(req "$2" PATCH start f4start | wc -l | tr -d ' ')"; done
echo "---- F4 / F5"
f4all(){ req "$1" PATCH f4start f4end | wc -l | tr -d ' '; }
f4ifv(){ req "$1" PATCH f4start f4end | body | /usr/bin/grep -c 'issue_field_values'; }
chk F4a "ifv-str (gh): PATCHes carrying issue_field_values between the edit and the end of the revert" "$(f4ifv ifv-gh-str)" 0
echo "  F4a detail: all PATCHes in the window: gh=$(f4all ifv-gh-str) omit=$(f4all ifv-omit-str) echo=$(f4all ifv-echo-str); with issue_field_values: omit=$(f4ifv ifv-omit-str) echo=$(f4ifv ifv-echo-str)"
echo "  F4a PATCH bodies seen for ifv-gh-str in the window (if any):"; req ifv-gh-str PATCH f4start f4end | body | sed 's/^/    /'
if [ "$F4OK" = 1 ]; then chk F4b "ifv-str: Ready=False SpecChangeOutsideCompareScope with the compareScope sentence (message in f4b-message.txt; FINDING/UNEXPECTED printed above if not)" "$F4B" yes
  if [ "$F4D" != NA ]; then chk F4d "ifv-str: condition held for 420 s with no clearing and 0 PATCHes carrying issue_field_values before the revert (PATCHes: $(req ifv-gh-str PATCH f4start f4revert | body | /usr/bin/grep -c issue_field_values))" "$F4D/$(req ifv-gh-str PATCH f4start f4revert | body | /usr/bin/grep -c issue_field_values)" yes/0; else echo "  F4d N/A (F4b never seen)"; fi
else echo "  F4b N/A (oasgen $VER < 1.8.1)"; fi
chk F4c "ifv-str: Ready True within 400 s after the revert to High" "$R_str" yes
echo "  INFO F4 controls: omit revert Ready=$R_omit, echo revert Ready=$R_echo"
echo "  F4c Ready path used: str=$P_str omit=$P_omit echo=$P_echo (observedGeneration | 45s-fallback | - = never accepted)"
for p in "gh ifv-gh-str" "omit ifv-omit-str" "echo ifv-echo-str"; do set -- $p
  chk "F5-$1" "PATCHes on $2 in the F5 window" "$(req "$2" PATCH f5start f5end | wc -l | tr -d ' ')" 0; done
echo "  last PATCH bodies of ifv-gh-str (up to 3): "; req ifv-gh-str PATCH start end | tail -3 | body | sed 's/^/    /'
echo "  GET count per issue in the F5 window: gh=$(req ifv-gh-str GET f5start f5end | wc -l | tr -d ' ') omit=$(req ifv-omit-str GET f5start f5end | wc -l | tr -d ' ') echo=$(req ifv-echo-str GET f5start f5end | wc -l | tr -d ' ')"
echo "  info: UNHANDLED 404s $(/usr/bin/grep -c UNHANDLED "$OUT/fake.log"); POSTs $(awk '$2=="POST"' "$OUT/fake.log" | wc -l | tr -d ' '); PATCHes $(awk '$2=="PATCH"' "$OUT/fake.log" | wc -l | tr -d ' ')"
echo "outputs in $OUT"

# ---- verdict: every EXPECT line must be PASS and no instrument may have failed
nexp=$(/usr/bin/grep -c '' "$OUT/expect.txt" 2>/dev/null || true); npass=$(/usr/bin/grep -c ': PASS$' "$OUT/expect.txt" 2>/dev/null || true)
nins=$(/usr/bin/grep -c '' "$OUT/instrument-failed.txt" 2>/dev/null || true)
nexp=${nexp:-0}; npass=${npass:-0}; nins=${nins:-0}
if [ "$nexp" -gt 0 ] && [ "$npass" = "$nexp" ] && [ "$nins" = 0 ]; then echo "RESULT: $npass/$nexp expectations pass"; exit 0; fi
echo "RESULT: $npass/$nexp expectations pass (SOME FAILED, see above; instrument failures=$nins)"; exit 1

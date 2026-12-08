#!/usr/bin/env bash
# pagelink: a pageNumber findby that ends on GitHub's Link header, oasgen-provider >= 1.14.0
# (krateo-platformops/oasgen-provider#1242). Collaborator, PullRequest and UserRepository declare
#   pagination.pageNumber.response.header: {name: Link, matches: 'rel="next"', absentMeans: lastPage}
# This layer drives the PullRequest RestDefinition of THIS chart (from the checkout) against a FAKE GitHub (fake.py, run as a pod,
# standard library only) that sends the Link header the way GitHub does: none at all when a result fits on one page; on a
# multi-page result rel="next"+rel="last" before the last page and only rel="prev"+rel="first" on it. No real GitHub, no real
# credential: the Secret holds the literal dummy-not-a-credential. Each case has its own repository (its own data and counts).
#
# The chart is installed with ALL kinds (33 RestDefinitions, one controller pod each) because part D reads every RD.
#
# Expectations, as EXPECT lines:
#   A  single page    the fake holds 3 PRs and sends NO Link header; a CR for an existing head/base is adopted (status.number set),
#                     zero POSTs; the fake got >= 1 listing GET (a stalled loop cannot pass), never asked for page 2, and sent no Link.
#   A0 single, absent the same single-page repo, target ABSENT: the end signal is consulted (a page with no match), lastPage ends the
#                     walk, so exactly 1 POST, page 2 never requested, >= 1 listing GET before the POST (log order).
#   B  multi page     105 PRs; page 1 (per_page=100) carries rel="next"+rel="last", page 2 carries only rel="prev"+rel="first"; a CR whose
#                     PR sits on page 2 is adopted with zero POSTs; the fake saw page=1 AND page=2 requested (>= 1 each).
#   C  absent         a head/base on neither page: both pages are requested BEFORE exactly ONE POST (status.number = 106).
#   D  every RD       for all 33 RDs, status.schemaWarnings has no entry with code PageNumberWithoutEndSignal (the code is read, never
#                     message text); all 33 are Ready (so a warning could have been written); the 3 RDs read back absentMeans lastPage
#                     from the cluster and exactly those 3 carry a pageNumber response. schemaWarnings items are STRINGS ("[Code] ..." or
#                     "validation error [Code] at ..."); the code is the leading bracketed token, nothing else in a message is matched.
#                     Positive control: a copy of the PullRequest RD WITHOUT a response block does get that code, so the instrument can
#                     see it.
#   CONTROL           patch the PullRequest RD in-cluster to absentMeans: indeterminate and wait for the patched value to read back (the
#                     controller reads the RD live, so it does not restart); CRs are created only after the readback, with fresh repos:
#   A-ctl             single page, no Link, target PRESENT: still adopted. The match short-circuit: the predicate runs on each page and a
#                     match returns at once (upstream WalkPaginated), so the end signal and absentMeans are consulted only on a page
#                     with NO match.
#   A0'               single page, no Link, target ABSENT: this is where absentMeans decides. No POST over a window longer than one
#                     resync, >= 1 listing GET (not a stalled loop), Ready not True, a Warning event (reason printed from the runtime,
#                     not asserted) and no create event. This proves absentMeans: lastPage is what makes A0 create.
#   B', C'            multi page WITH Link: verdicts identical to B and C. This proves absentMeans is not consulted when the header is
#                     present. lastPage is restored at the end and read back.
# Instrument failures (an empty fake log, a marker that does not land, an unreadable RD, a missing capture) are recorded and fail
# the job; they are never read as a zero.
#
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
# Exit 0 only if every expectation passes and no instrument failed. Output ends with a RESULT line.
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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/pagelink}"
mkdir -p "$OUT"
CTX="$context"; NS=krateo-system
CRD_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider-crds"
OASGEN_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider"
# python:3.12-alpine, multi-arch index digest; the fake only needs the stdlib
FAKE_IMAGE="docker.io/library/python:3.12-alpine@sha256:c5ba3deef00c7758561a0f03c26f44f10589263d40e732b8748e0d1f38f6dd89"
ifail(){ echo "$*"; echo "$*" >> "$OUT/instrument-failed.txt"; }
ex(){ echo "  EXPECT $1: $2"; echo "$1: $2" >> "$OUT/expect.txt"; }
# check <description> <test command...>: PASS when the command succeeds
check(){ local d=$1; shift; if "$@"; then ex "$d" PASS; else ex "$d" FAIL; fi; }

K=(kubectl --context "$CTX" --request-timeout=60s)
KD=(kubectl --context "$CTX")                 # no request timeout: used for the long delete waits
H=(helm --kube-context "$CTX")
RD=github-provider-kog-pullrequest; DEP=$RD-controller; PR=pullrequests.github.krateo.io
FAKEURL=http://fake.krateo-system.svc.cluster.local:8080
OWNER=fakeorg
NKINDS=33
ts(){ date -u +%FT%TZ; }
W=
rm -f "$OUT/expect.txt" "$OUT/instrument-failed.txt"

# ---- refusals before anything exists
[ -f "$here/fake.py" ] || { echo "REFUSE: $here/fake.py missing"; exit 2; }
if "${K[@]}" get crd restdefinitions.ogen.krateo.io >/dev/null 2>&1; then
  echo "exit 2: restdefinitions.ogen.krateo.io already exists in $CTX; this harness needs a kind cluster without oasgen-provider" >&2; exit 2
fi
cleanup(){ echo "[$(ts)] cleanup"; [ -n "$W" ] && rm -rf "${W:?}"; }
trap cleanup EXIT; trap 'echo interrupted; exit 130' INT TERM
W=$(mktemp -d)
cp -R "$root/chart" "$W/c"; sed -i.bak 's/CHART_VERSION/0.0.0-probe/g;s/APP_VERSION/0.0.0-probe/g' "$W/c/Chart.yaml"; rm -f "$W/c/Chart.yaml.bak"
echo "chart $(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo unknown); oasgen $VER; out $OUT"
# the number of RestDefinitions the chart renders is the denominator of part D
NRENDER=$(helm template github-provider-kog "$W/c" -n $NS | /usr/bin/grep -c '^kind: RestDefinition$')
[ "$NRENDER" = "$NKINDS" ] || { echo "exit 2: helm template renders $NRENDER RestDefinitions, this harness expects $NKINDS"; exit 2; }

# status.schemaWarnings items are STRINGS: "[Code] ...", "generation error [Code] ..." or "validation error [Code] ..." (upstream
# oas2jsonschema/errors.go builds "%s [%s]"). The code is the first bracketed token at the start; the rest of the message
# is never matched (it holds other bracketed words such as [object], [string] and []). Anything that is not a string or has no
# leading code reads NOCODE/NOTSTRING, which is counted as an instrument failure, never as "no warning".
JQCODE='def wcode: if type=="string" then ((capture("^(?:generation error |validation error )?\\[(?<c>[A-Za-z][A-Za-z0-9]*)\\]") // {c: "NOCODE"}) | .c) else "NOTSTRING" end;'
# ---- instrument self-test: the code extractor over the five documented shapes of a schemaWarnings string
got=$(printf '%s\n' '["[DuplicateParameter] at spec.id: x [string]","[CRDGenWarning] y","generation error [PathNotFound] at spec.resource.verbsDescription[0].path: z","generation error [PathNotFound]: w","validation error [TypeMismatch] at spec.id: v []"]' \
  | jq -r "$JQCODE"'[.[]|wcode]|join(",")' 2>"$OUT/selftest-jq.err") || got="jq failed: $(head -c 200 "$OUT/selftest-jq.err")"
if [ "$got" = "DuplicateParameter,CRDGenWarning,PathNotFound,PathNotFound,TypeMismatch" ]; then echo "  extractor self-test: $got"
else ifail "  INSTRUMENT FAILED: schemaWarnings code extractor self-test got '$got'"; fi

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
# instrument check: a marker that never reaches the log would make every count read 0, so prove one lands first
"${K[@]}" -n $NS exec deploy/fake -- wget -q -O /dev/null "http://127.0.0.1:8080/_marker/probe" || { echo "marker probe failed (wget missing?)"; exit 4; }
"${K[@]}" -n $NS logs deploy/fake --tail=-1 | has -F ' /_marker/probe 200 ' || { echo "marker probe not in the fake log"; exit 4; }
echo "  marker probe present in the fake log"
# instrument check 2: the fake really sends what it claims (proved from inside the cluster, before any controller is involved)
"${K[@]}" -n $NS exec deploy/fake -- wget -q -S -O /dev/null "http://127.0.0.1:8080/repos/$OWNER/multi-probe/pulls?state=open&per_page=100&page=1" 2>"$OUT/fake-selfcheck.txt" || true
has -F 'rel="next"' "$OUT/fake-selfcheck.txt" || { echo "fake self-check: no rel=\"next\" on page 1 of a 105-item list"; exit 4; }
echo "  fake self-check: page 1 of 105 items carries rel=\"next\""

# ---- the chart, ALL kinds, against the fake
"${H[@]}" install github-provider-kog "$W/c" -n $NS --set githubBaseUrl=$FAKEURL --wait --timeout 10m >/dev/null || { echo "helm install of the chart failed"; exit 4; }
nready=0
for i in $(seq 1 90); do
  nready=$("${K[@]}" -n $NS get restdefinitions -o json 2>/dev/null | jq '[.items[] | select(any(.status.conditions[]?; .type=="Ready" and .status=="True"))] | length' 2>/dev/null || echo 0)
  [ "${nready:-0}" = "$NKINDS" ] && break; sleep 20; done
echo "[$(ts)] RDs Ready: ${nready:-0} of $NKINDS"
if [ "${nready:-0}" != "$NKINDS" ]; then echo "RDs NOT READY. Conditions of the ones that are not:"
  "${K[@]}" -n $NS get restdefinitions -o json | jq -r '.items[] | select(any(.status.conditions[]?; .type=="Ready" and .status=="True") | not) | "\(.metadata.name): \(.status.conditions)"'; exit 4; fi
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
fakelog(){ "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake-$1.log" 2>&1; [ -s "$OUT/fake-$1.log" ] || ifail "  INSTRUMENT FAILED: fake log $1 empty"; }
rdclog(){ "${K[@]}" -n $NS logs deploy/$DEP --tail=-1 --timestamps > "$OUT/rdc-$1.log" 2>&1; }
applycr(){ local cr=$1 repo=$2 head=$3
  "${K[@]}" apply -f - >/dev/null <<YAML
apiVersion: github.krateo.io/$V
kind: PullRequest
metadata: {name: $cr, namespace: $NS}
spec: {configurationRef: {name: cfg}, owner: $OWNER, repo: $repo, head: "$head", base: main, title: "title-$head", body: throwaway}
YAML
}
crnum(){ "${K[@]}" -n $NS get $PR "$1" -o jsonpath='{.status.number}' 2>/dev/null; }
# waitnum <cr> <seconds>: poll status.number
waitnum(){ local i n=$(( $2 / 10 )); for i in $(seq 1 "$n"); do [ -n "$(crnum "$1")" ] && return 0; sleep 10; done; return 1; }
# readyof <cr>: "<status>/<reason>" of the Ready condition, or "none"
readyof(){ "${K[@]}" -n $NS get $PR "$1" -o json 2>/dev/null | jq -r '([.status.conditions[]?|select(.type=="Ready")][0]) as $c | if $c then "\($c.status)/\($c.reason // "-")" else "none" end'; }
# warnev <cr> <seconds>: poll until the CR has a Warning event; prints nothing
warnev(){ local i n=$(( $2 / 10 ))
  for i in $(seq 1 "$n"); do
    [ "$("${K[@]}" -n $NS get events --field-selector involvedObject.name="$1" -o json 2>/dev/null | jq '[.items[]|select(.type=="Warning")]|length' 2>/dev/null)" -ge 1 ] 2>/dev/null && return 0; sleep 10; done; return 1; }
dropcr(){ "${KD[@]}" -n $NS delete $PR "$1" --wait=true --timeout=180s >/dev/null 2>&1 || echo "  [$(ts)] warning: CR $1 not gone within 180 s (its repository is unique, so later cases are unaffected)"; }
# fake-log queries over the WHOLE log, scoped by repository (each case owns one) so no time segment is needed
nposts(){ awk -v p="/repos/$OWNER/$1/pulls" -v h="head=$2" '$2=="POST" && $3==p { for(i=6;i<=NF;i++) if ($i==h) c++ } END { print c+0 }' "$OUT/fake-$3.log"; }
# listing GETs of repo $1 (the request path starts with /repos/<owner>/<repo>/pulls?), optionally only page $2 (or "any")
nlist(){ awk -v pre="/repos/$OWNER/$1/pulls?" -v pg="$2" '$2=="GET" && index($3, pre)==1 { if (pg=="any" || $3 ~ ("[?&]page=" pg "(&|$)")) c++ } END { print c+0 }' "$OUT/fake-$3.log"; }
# listing GETs of repo $1 whose response the fake logged as link=$2
nlink(){ awk -v pre="/repos/$OWNER/$1/pulls?" -v k="link=$2" '$2=="GET" && index($3, pre)==1 { for(i=5;i<=NF;i++) if ($i==k) c++ } END { print c+0 }' "$OUT/fake-$3.log"; }
# both listing pages were requested before the first POST for the head
pages_before_post(){ awk -v p="/repos/$OWNER/$1/pulls" -v pre="/repos/$OWNER/$1/pulls?" -v h="head=$2" '
  $2=="GET" && index($3, pre)==1 && $3 ~ /[?&]page=1(&|$)/ { p1=1 }
  $2=="GET" && index($3, pre)==1 && $3 ~ /[?&]page=2(&|$)/ { p2=1 }
  $2=="POST" && $3==p { for(i=6;i<=NF;i++) if ($i==h) { if (p1 && p2) ok=1; exit } }
  END { exit ok ? 0 : 1 }' "$OUT/fake-$3.log"; }
# a listing GET happened before the first POST for the head
list_before_post(){ awk -v p="/repos/$OWNER/$1/pulls" -v pre="/repos/$OWNER/$1/pulls?" -v h="head=$2" '
  $2=="GET" && index($3, pre)==1 { g=1 }
  $2=="POST" && $3==p { for(i=6;i<=NF;i++) if ($i==h) { if (g) ok=1; exit } }
  END { exit ok ? 0 : 1 }' "$OUT/fake-$3.log"; }
eq(){ [ "$1" = "$2" ]; }
ge1(){ [ "${1:-0}" -ge 1 ] 2>/dev/null; }

# ---- baseline cases A, B, C (absentMeans: lastPage, as the chart ships it)
echo; echo "[$(ts)] ===== read back absentMeans on the PullRequest RD before the cases ====="
absent_of(){ "${K[@]}" -n $NS get restdefinition "$1" -o json 2>/dev/null | jq -r '[.spec.resource.verbsDescription[]? | select(.action=="findby") | (.pagination.pageNumber.response.header.absentMeans // "ABSENT")] | if length==0 then "NOFINDBY" else .[0] end'; }
echo "  PullRequest RD absentMeans: $(absent_of $RD)"

echo; echo "[$(ts)] ===== A, B, C ====="
applycr pl-a single pl/s2; applycr pl-a0 single-a0 pl/absent; applycr pl-b multi-b pl/m001; applycr pl-c multi-c pl/absent
waitnum pl-a 300 || echo "  [$(ts)] pl-a: no status.number after 300 s"
waitnum pl-a0 300 || echo "  [$(ts)] pl-a0: no status.number after 300 s"
waitnum pl-b 300 || echo "  [$(ts)] pl-b: no status.number after 300 s"
waitnum pl-c 300 || echo "  [$(ts)] pl-c: no status.number after 300 s"
sleep 60     # dwell: a late POST or a late page request would show up here
for cr in pl-a pl-a0 pl-b pl-c; do echo "  $cr: status.number=$(crnum $cr) Ready=$(readyof $cr)"; done
na=$(crnum pl-a); na0=$(crnum pl-a0); nb=$(crnum pl-b); nc=$(crnum pl-c)
fakelog base
echo "  fake listing GETs: single $(nlist single any base), single-a0 $(nlist single-a0 any base), multi-b $(nlist multi-b any base), multi-c $(nlist multi-c any base)"

echo; echo "---- A: single page, no Link header, adopt"
check "A1 pl-a adopted the existing PR (status.number 2 for head pl/s2)" eq "$na" 2
check "A2 zero POSTs for pl/s2 on repo single (got $(nposts single pl/s2 base))" eq "$(nposts single pl/s2 base)" 0
check "A3 >= 1 listing GET reached the fake for repo single (got $(nlist single any base)); a stalled loop cannot pass" ge1 "$(nlist single any base)"
check "A4 the fake sent no Link header on any single-repo listing (none=$(nlink single none base) of $(nlist single any base)) and page 2 was never requested (got $(nlist single 2 base))" \
  bash -c '[ "$1" = "$2" ] && [ "$2" -ge 1 ] && [ "$3" = 0 ]' _ "$(nlink single none base)" "$(nlist single any base)" "$(nlist single 2 base)"

echo; echo "---- A0: single page, no Link header, target ABSENT: the end signal is consulted (page with no match), lastPage ends the walk, one create"
check "A0-1 exactly 1 POST for pl/absent on repo single-a0 (got $(nposts single-a0 pl/absent base))" eq "$(nposts single-a0 pl/absent base)" 1
check "A0-2 page 2 was never requested on single-a0 (got $(nlist single-a0 2 base)) and the fake sent no Link (none=$(nlink single-a0 none base) of $(nlist single-a0 any base) listings)" \
  bash -c '[ "$1" = 0 ] && [ "$2" = "$3" ] && [ "$3" -ge 1 ]' _ "$(nlist single-a0 2 base)" "$(nlink single-a0 none base)" "$(nlist single-a0 any base)"
a03(){ list_before_post "$1" "$2" "$3" && [ "$4" = 4 ]; }
check "A0-3 >= 1 listing GET BEFORE that POST (log order); pl-a0 has status.number 4 (got '$na0')" a03 single-a0 pl/absent base "$na0"

echo; echo "---- B: multi page, the PR is on page 2, adopt"
check "B1 pl-b adopted the PR on page 2 (status.number 1 for head pl/m001)" eq "$nb" 1
check "B2 zero POSTs for pl/m001 on repo multi-b (got $(nposts multi-b pl/m001 base))" eq "$(nposts multi-b pl/m001 base)" 0
check "B3 >= 1 request for page=1 (got $(nlist multi-b 1 base)); a stalled loop cannot pass" ge1 "$(nlist multi-b 1 base)"
check "B4 >= 1 request for page=2 (got $(nlist multi-b 2 base))" ge1 "$(nlist multi-b 2 base)"
check "B5 the fake sent rel=\"next\"+rel=\"last\" on page 1 (got $(nlink multi-b next+last base)) and only rel=\"prev\"+rel=\"first\" on page 2 (got $(nlink multi-b prev+first base))" \
  bash -c '[ "$1" -ge 1 ] && [ "$2" -ge 1 ]' _ "$(nlink multi-b next+last base)" "$(nlink multi-b prev+first base)"

echo; echo "---- C: head/base on neither page, both pages walked, then exactly one POST"
check "C1 exactly 1 POST for pl/absent on repo multi-c (got $(nposts multi-c pl/absent base))" eq "$(nposts multi-c pl/absent base)" 1
check "C2 pages 1 and 2 were both requested BEFORE that POST" pages_before_post multi-c pl/absent base
check "C3 pl-c has status.number 106 after the create (got '$nc')" eq "$nc" 106
for cr in pl-a pl-a0 pl-b pl-c; do dropcr $cr; done

# ---- D: all 33 RDs
echo; echo "[$(ts)] ===== D: schemaWarnings and absentMeans on all RestDefinitions ====="
"${K[@]}" -n $NS get restdefinitions -o json > "$OUT/restdefinitions.json" 2>"$OUT/restdefinitions.err"
if ! jq -e '.items|type=="array"' "$OUT/restdefinitions.json" >/dev/null 2>&1; then ifail "  INSTRUMENT FAILED: restdefinitions.json unreadable ($(head -c 200 "$OUT/restdefinitions.err"))"
else
  nrd=$(jq '.items|length' "$OUT/restdefinitions.json")
  nrdy=$(jq '[.items[]|select(any(.status.conditions[]?; .type=="Ready" and .status=="True"))]|length' "$OUT/restdefinitions.json")
  jqrd(){ jq -r "$JQCODE$1" "$OUT/restdefinitions.json" 2>"$OUT/restdefinitions-jq.err" || { ifail "  INSTRUMENT FAILED: jq failed on restdefinitions.json: $(head -c 300 "$OUT/restdefinitions-jq.err")"; echo -1; }; }
  nwarn=$(jqrd '[.items[]|select(any(.status.schemaWarnings[]?; wcode=="PageNumberWithoutEndSignal"))]|length')
  nany=$(jqrd '[.items[]|select((.status.schemaWarnings // [])|length>0)]|length')
  nbad=$(jqrd '[.items[]|.status.schemaWarnings[]?|wcode|select(.=="NOCODE" or .=="NOTSTRING")]|length')
  [ "$nbad" = 0 ] || ifail "  INSTRUMENT FAILED: $nbad schemaWarnings entries have no leading [Code] (or are not strings); the format changed or the capture is wrong"
  echo "  RestDefinitions: $nrd; Ready: $nrdy; with any schemaWarnings: $nany; with code PageNumberWithoutEndSignal: $nwarn"
  jqrd '.items[]|select((.status.schemaWarnings // [])|length>0)|"    \(.metadata.name): \([.status.schemaWarnings[]|wcode]|join(","))"'
  check "D1 $nrd of $NKINDS RestDefinitions are Ready (a warning could have been written for each)" bash -c '[ "$1" = "$3" ] && [ "$2" = "$3" ]' _ "$nrd" "$nrdy" "$NKINDS"
  check "D2 $nwarn of $nrd RestDefinitions carry schemaWarnings code PageNumberWithoutEndSignal (must be 0)" eq "$nwarn" 0
  names=$(jq -r '[.items[] | select(any(.spec.resource.verbsDescription[]?; (.pagination.pageNumber.response.header // null) == {name:"Link", matches:"rel=\"next\"", absentMeans:"lastPage"})) | .metadata.name] | sort | join(" ")' "$OUT/restdefinitions.json")
  npr=$(jq '[.items[] | select(any(.spec.resource.verbsDescription[]?; (.pagination.pageNumber.response // null) != null or (.correlation.observe.pagination.pageNumber.response // null) != null))] | length' "$OUT/restdefinitions.json")
  echo "  RDs reading back exactly {name: Link, matches: rel=\"next\", absentMeans: lastPage}: $names"
  check "D3 the 3 RDs collaborator, pullrequest, userrepository read back absentMeans lastPage from the cluster" \
    eq "$names" "github-provider-kog-collaborator github-provider-kog-pullrequest github-provider-kog-userrepository"
  check "D4 exactly 3 of $nrd RDs carry a pageNumber response block (got $npr)" eq "$npr" 3
fi
# positive control: the same RD WITHOUT a response block must draw the code, or the check above cannot see it
"${K[@]}" -n $NS get restdefinition $RD -o json | jq '
  .metadata = {name: "pagelink-ctl-noresponse", namespace: .metadata.namespace}
  | del(.status)
  | .spec.resource.kind = "PagelinkCtl"
  | (.spec.resource.verbsDescription[] | select(.action=="findby") | .pagination.pageNumber) |= del(.response)' > "$W/noresponse.json" \
  && "${K[@]}" apply -f "$W/noresponse.json" >/dev/null || ifail "  INSTRUMENT FAILED: could not apply the no-response control RestDefinition"
seen=; parsed=0
for i in $(seq 1 30); do
  if "${K[@]}" -n $NS get restdefinition pagelink-ctl-noresponse -o json > "$W/ctlrd.json" 2>"$OUT/ctlrd.err" \
     && sv=$(jq -r "$JQCODE"'[.status.schemaWarnings[]?|wcode]|join(",")' "$W/ctlrd.json" 2>>"$OUT/ctlrd.err"); then
    parsed=1; seen=$sv; case ",$seen," in *,PageNumberWithoutEndSignal,*) break;; esac
  fi
  sleep 10; done
[ "$parsed" = 1 ] || ifail "  INSTRUMENT FAILED: could not read or parse the control RD's schemaWarnings: $(head -c 300 "$OUT/ctlrd.err")"
echo "  control RD without a response block: schemaWarnings codes: '$seen'"
check "D5 positive control: a pageNumber RD with no response block draws code PageNumberWithoutEndSignal (the check in D2 can see it)" bash -c 'case ",$1," in *,PageNumberWithoutEndSignal,*) exit 0;; esac; exit 1' _ "$seen"
"${KD[@]}" -n $NS delete restdefinition pagelink-ctl-noresponse --wait=true --timeout=120s >/dev/null 2>&1 || echo "  warning: control RD not removed within 120 s"

# ---- CONTROL: absentMeans: indeterminate
echo; echo "[$(ts)] ===== CONTROL: PullRequest RD patched to absentMeans: indeterminate ====="
# The RD is read LIVE by rest-dynamic-controller on every call (upstream getter.go Get(): "a value edit takes effect on the next
# reconcile with no restart"), so the controller pod set does NOT change after the patch and no pod wait is made. What is waited
# for is the readback of the patched value from the cluster; the control CRs are created only AFTER that readback, so every
# reconcile of them sees the patched RD.
setabsent(){ local val=$1 i k got=
  i=$("${K[@]}" -n $NS get restdefinition $RD -o json | jq '[.spec.resource.verbsDescription|to_entries[]|select(.value.action=="findby")|.key]|if length==1 then .[0] else error("expected one findby verb") end') || { ifail "  INSTRUMENT FAILED: cannot find the findby verb index of $RD"; return 1; }
  "${K[@]}" -n $NS patch restdefinition $RD --type=json -p "[{\"op\":\"replace\",\"path\":\"/spec/resource/verbsDescription/$i/pagination/pageNumber/response/header/absentMeans\",\"value\":\"$val\"}]" >/dev/null || { ifail "  INSTRUMENT FAILED: patch of absentMeans=$val refused"; return 1; }
  for k in $(seq 1 12); do got=$(absent_of $RD); [ "$got" = "$val" ] && break; sleep 10; done
  echo "  [$(ts)] patched findby verb #$i to absentMeans: $val; RD reads back: $got"
  [ "$got" = "$val" ] || ifail "  INSTRUMENT FAILED: the RD did not read back absentMeans $val after the patch (got $got)"
  for k in $(seq 1 30); do [ "$("${K[@]}" -n $NS get restdefinition $RD -o json | jq -r '[.status.conditions[]?|select(.type=="Ready")][0].status')" = True ] && break; sleep 10; done; }
setabsent indeterminate
ctl_val=$(absent_of $RD)
check "CTL0 the RD in the cluster reads back absentMeans indeterminate (got $ctl_val)" eq "$ctl_val" indeterminate

applycr pl-a-ctl single-ctl pl/s2; applycr pl-a0-ctl single-a0-ctl pl/absent; applycr pl-b-ctl multi-b-ctl pl/m001; applycr pl-c-ctl multi-c-ctl pl/absent
waitnum pl-a-ctl 300 || echo "  [$(ts)] pl-a-ctl: no status.number after 300 s"
warnev pl-a0-ctl 300 || echo "  [$(ts)] pl-a0-ctl: no Warning event after 300 s"
waitnum pl-b-ctl 300 || echo "  [$(ts)] pl-b-ctl: no status.number after 300 s"
waitnum pl-c-ctl 300 || echo "  [$(ts)] pl-c-ctl: no status.number after 300 s"
# dwell for A0': no POST may appear over a window longer than one resync of the controller. rest-dynamic-controller resyncs every
# 3 minutes (REST_CONTROLLER_RESYNC_INTERVAL default 180 s) and caps its error retry at 90 s (the figures hack/floor-runtime.sh
# waits on), so 200 s here, after the CR has existed for several minutes already, covers a full resync.
sleep 200
for cr in pl-a-ctl pl-a0-ctl pl-b-ctl pl-c-ctl; do echo "  $cr: status.number=$(crnum $cr) Ready=$(readyof $cr)"; done
"${K[@]}" -n $NS get $PR pl-a0-ctl -o json | jq -r '.status.conditions[]?|"    condition \(.type)=\(.status)/\(.reason // "-"): \((.message // "")|gsub("\n";" ")|.[0:300])"'
"${K[@]}" -n $NS get events --field-selector involvedObject.name=pl-a0-ctl -o json > "$OUT/events-pl-a0-ctl.json" 2>"$OUT/events-pl-a0-ctl.err"
if ! jq -e '.items|type=="array"' "$OUT/events-pl-a0-ctl.json" >/dev/null 2>&1; then ifail "  INSTRUMENT FAILED: events-pl-a0-ctl.json unreadable: $(head -c 200 "$OUT/events-pl-a0-ctl.err")"; fi
jq -r '.items[]? | "    event \(.type) \(.reason) x\(.count // 1): \(.message|gsub("\n";" ")|.[0:300])"' "$OUT/events-pl-a0-ctl.json"
nwev=$(jq '[.items[]?|select(.type=="Warning")]|length' "$OUT/events-pl-a0-ctl.json" 2>"$OUT/events-jq.err") || { ifail "  INSTRUMENT FAILED: jq on the events failed: $(head -c 200 "$OUT/events-jq.err")"; nwev=0; }
ncreated=$(jq '[.items[]?|select(.reason|test("^Created"))]|length' "$OUT/events-pl-a0-ctl.json" 2>"$OUT/events-jq.err") || { ifail "  INSTRUMENT FAILED: jq on the events failed: $(head -c 200 "$OUT/events-jq.err")"; ncreated=-1; }
rd_a0=$(readyof pl-a0-ctl)
na2=$(crnum pl-a-ctl); nb2=$(crnum pl-b-ctl); nc2=$(crnum pl-c-ctl); na02=$(crnum pl-a0-ctl)
fakelog ctl
echo "  fake listing GETs: single-ctl $(nlist single-ctl any ctl), single-a0-ctl $(nlist single-a0-ctl any ctl), multi-b-ctl $(nlist multi-b-ctl any ctl), multi-c-ctl $(nlist multi-c-ctl any ctl)"

echo; echo "---- A-ctl: single page, no Link header, target PRESENT, absentMeans indeterminate: still adopted"
# The match short-circuit invariant: upstream WalkPaginated runs the predicate on each page and returns the match at once ("we
# do not continue pagination once a match is found"); the end signal, and so absentMeans, is consulted only on a page with NO
# match. A present target is therefore adopted under either absentMeans value.
check "A-ctl1 pl-a-ctl adopted the existing PR (status.number 2 for head pl/s2)" eq "$na2" 2
check "A-ctl2 zero POSTs for pl/s2 on repo single-ctl (got $(nposts single-ctl pl/s2 ctl))" eq "$(nposts single-ctl pl/s2 ctl)" 0
check "A-ctl3 >= 1 listing GET reached the fake for repo single-ctl (got $(nlist single-ctl any ctl)), all without a Link header (none=$(nlink single-ctl none ctl))" \
  bash -c '[ "$1" -ge 1 ] && [ "$1" = "$2" ]' _ "$(nlist single-ctl any ctl)" "$(nlink single-ctl none ctl)"

echo; echo "---- A0': single page, no Link header, target ABSENT, absentMeans indeterminate: no create, surfaced"
check "A0'1 zero POSTs for pl/absent on repo single-a0-ctl over the window (got $(nposts single-a0-ctl pl/absent ctl)) and pl-a0-ctl has no status.number ('$na02')" \
  bash -c '[ "$1" = 0 ] && [ -z "$2" ]' _ "$(nposts single-a0-ctl pl/absent ctl)" "$na02"
check "A0'2 >= 1 listing GET reached the fake for repo single-a0-ctl (got $(nlist single-a0-ctl any ctl)), so zero POSTs is not a stalled loop; page 2 requested: $(nlist single-a0-ctl 2 ctl)" ge1 "$(nlist single-a0-ctl any ctl)"
check "A0'3 Ready is not True (got $rd_a0)" bash -c 'case "$1" in True/*) exit 1;; esac; exit 0' _ "$rd_a0"
check "A0'4 the runtime surfaced it with a Warning event ($nwev; reason(s): $(jq -r '[.items[]?|select(.type=="Warning")|.reason]|unique|join(",")' "$OUT/events-pl-a0-ctl.json" 2>/dev/null))" ge1 "$nwev"
check "A0'5 no event is a create (events with a reason starting Created: $ncreated)" eq "$ncreated" 0

echo; echo "---- B': multi page with Link, absentMeans indeterminate: identical to B"
check "B'1 pl-b-ctl adopted the PR on page 2 (status.number 1)" eq "$nb2" 1
check "B'2 zero POSTs for pl/m001 on repo multi-b-ctl (got $(nposts multi-b-ctl pl/m001 ctl))" eq "$(nposts multi-b-ctl pl/m001 ctl)" 0
check "B'3 page=1 requested $(nlist multi-b-ctl 1 ctl) time(s), page=2 requested $(nlist multi-b-ctl 2 ctl) time(s), both >= 1" \
  bash -c '[ "$1" -ge 1 ] && [ "$2" -ge 1 ]' _ "$(nlist multi-b-ctl 1 ctl)" "$(nlist multi-b-ctl 2 ctl)"

echo; echo "---- C': absent from both pages, absentMeans indeterminate: identical to C"
check "C'1 exactly 1 POST for pl/absent on repo multi-c-ctl (got $(nposts multi-c-ctl pl/absent ctl))" eq "$(nposts multi-c-ctl pl/absent ctl)" 1
check "C'2 pages 1 and 2 were both requested BEFORE that POST" pages_before_post multi-c-ctl pl/absent ctl
check "C'3 pl-c-ctl has status.number 106 (got '$nc2')" eq "$nc2" 106
for cr in pl-a-ctl pl-a0-ctl pl-b-ctl pl-c-ctl; do dropcr $cr; done

# ---- restore, and prove it
echo; echo "[$(ts)] ===== restore absentMeans: lastPage ====="
setabsent lastPage
check "RESTORE the RD in the cluster reads back absentMeans lastPage again (got $(absent_of $RD))" eq "$(absent_of $RD)" lastPage

marker_end(){ "${K[@]}" -n $NS exec deploy/fake -- wget -q -T 5 -O /dev/null "http://127.0.0.1:8080/_marker/run-end" 2>/dev/null || ifail "  INSTRUMENT FAILED: fake unresponsive at the end marker"; }
marker_end; fakelog all; rdclog all
echo "outputs in $OUT"

# ---- verdict: every EXPECT line must be PASS and no instrument may have failed
nexp=$(/usr/bin/grep -c '' "$OUT/expect.txt" 2>/dev/null || true); npass=$(/usr/bin/grep -c ': PASS$' "$OUT/expect.txt" 2>/dev/null || true)
nins=$(/usr/bin/grep -c '' "$OUT/instrument-failed.txt" 2>/dev/null || true)
nexp=${nexp:-0}; npass=${npass:-0}; nins=${nins:-0}
if [ "$nexp" -gt 0 ] && [ "$npass" = "$nexp" ] && [ "$nins" = 0 ]; then
  echo "RESULT: $npass/$nexp expectations pass"; exit 0
fi
echo "RESULT: $npass/$nexp expectations pass (SOME FAILED, see above; instrument failures=$nins)"; exit 1

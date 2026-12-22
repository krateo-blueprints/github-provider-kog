#!/usr/bin/env bash
# unans1019: oasgen-provider krateo-platformops/oasgen-provider#1019. A kind whose existence check is PERMANENTLY unanswerable
# (ExistenceAnswerable=False: Issue, Milestone) must report Ready=False/CreateOutcomeUnanswerable ("and never will"; named
# CreateOutcomeUnknown before oasgen 1.8.0) and release its finalizer on delete without a delete call, EVEN WHEN the controller
# cannot READ the credential Secret. Before the #1019 fix (1.5.2) the credential read failed first, the kind was never classified
# as unanswerable, and the CR escalated like an answerable one (CreateOutcomeUnresolved, then DeletionWaitsOnCreateOutcome with
# the delete blocked). No GitHub access at all: the base URL is https://github.invalid and the credential is the literal
# dummy-not-a-credential.
#
# usage: run.sh <oasgen-provider version> --context kind-<name> [--root <repo root>] [--out <dir>]
#   1.5.1 = BEFORE; X.Y.Z in [1.5.2, 1.8.0) = AFTER; 1.8.0-rc.N (N>=2) and any X.Y.Z >= 1.8.0 = UNANS (reason
#   CreateOutcomeUnanswerable); other versions are refused. Exit 0 only if every expectation passes; output ends with RESULT.
# Arms, all in one cluster (kinds Issue, Milestone, Label):
#  1. Milestone-unreadable: its MilestoneConfiguration tokenRef names a Secret in namespace unans-nogrant, which DOES NOT EXIST.
#     oasgen grants a controller Secret read only through a per-Configuration Role written in the Secret's namespace; with no such
#     namespace no Role can be written, so the controller ServiceAccount has no grant and a read answers Forbidden. Verified by
#     kubectl auth can-i (must be "no") and, where the version still reads the credential, a Forbidden in the controller log.
#  2. Issue-readable (control): tokenRef gh-token in krateo-system; the CR is applied only once can-i for the Issue ServiceAccount
#     is "yes". Issue declares no delete verb, so on >= 1.8.0 its delete is released with one Warning DeleteNotDeclared
#     (never ExternalResourceKeptExistenceUnanswerable); Milestone declares delete and still expects exactly one Kept event.
#  3. Label (positive control, answerable): escalates CreateOutcomeUnknown -> CreateOutcomeUnresolved (phase 1), then
#     DeletionWaitsOnCreateOutcome after the delete (phase 2), with exactly one log line and one Warning event per escalation,
#     and the delete held (finalizer kept).
# CRs are applied WITH krateo.io/external-create-pending 20 minutes in the past plus the controller finalizer.
# Phase 1 (not deleting): snapshot every 15 s for 8 min. Phase 2: delete --wait=false, poll every 10 s for 300 s.
# Annotations (the four krateo.io/external-create-* ones) are checked after apply, before phase 1 and at its end, and the
# controllers' createOutcomeUnresolvedAfter startup value must be the number 0. Empty captures print INSTRUMENT FAILED,
# never a zero. analyze.py holds every expectation (28 on oasgen >= 1.8.0) and prints RESULT.
set -uo pipefail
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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/unans1019}"
mkdir -p "$OUT"
CTX="$context"; NS=krateo-system
CRD_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider-crds"
OASGEN_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider"
# python:3.12-alpine, multi-arch index digest; the fake only needs the stdlib
FAKE_IMAGE="docker.io/library/python:3.12-alpine@sha256:c5ba3deef00c7758561a0f03c26f44f10589263d40e732b8748e0d1f38f6dd89"
# a failed instrument is recorded as well as printed, so the final verdict cannot miss it
ifail(){ echo "$*"; echo "$*" >> "$OUT/instrument-failed.txt"; }

if [ "$VER" = 1.5.1 ]; then MODE=before
elif [[ "$VER" =~ ^1[.]8[.]0-rc[.]([0-9]+)$ ]] && [ "${BASH_REMATCH[1]}" -ge 2 ]; then MODE=unans
elif [[ "$VER" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] && [ "$(printf '%s\n1.8.0\n' "$VER" | sort -V | head -1)" = 1.8.0 ]; then MODE=unans
elif [[ "$VER" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] && [ "$(printf '%s\n1.5.2\n' "$VER" | sort -V | head -1)" = 1.5.2 ]; then MODE=after
else echo "REFUSE: version $VER is none of 1.5.1 (BEFORE), X.Y.Z in [1.5.2, 1.8.0) (AFTER), 1.8.0-rc.N (N>=2) or X.Y.Z >= 1.8.0 (UNANS)"; exit 2; fi
echo "mode: $MODE (oasgen $VER)"
BASE=https://github.invalid
K=(kubectl --context "$CTX" --request-timeout=60s); H=(helm --kube-context "$CTX")
ts(){ date -u +%FT%TZ; }
now(){ python3 -I -c 'import time; print("%.3f" % time.time())'; }
[ -f "$here/analyze.py" ] || { echo "REFUSE: $here/analyze.py missing"; exit 2; }

if "${K[@]}" get crd restdefinitions.ogen.krateo.io >/dev/null 2>&1; then
  echo "exit 2: restdefinitions.ogen.krateo.io already exists in $CTX; this harness needs a kind cluster without oasgen-provider" >&2; exit 2
fi

W=$(mktemp -d)
cleanup(){ rm -rf "${W:?}"; }
trap cleanup EXIT
trap 'exit 130' INT TERM
cp -R "$root/chart" "$W/chart"
sed -i.bak -e "s/CHART_VERSION/0.0.0-main/" -e "s/APP_VERSION/0.0.0-main/" "$W/chart/Chart.yaml"; rm -f "$W/chart/Chart.yaml.bak"
echo "[$(ts)] oasgen $VER + github-provider-kog $(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo unknown), kinds Issue Milestone Label, base $BASE, mode $MODE"
"${K[@]}" create ns $NS >/dev/null
"${H[@]}" install oasgen-provider-crds "$CRD_CHART" --version "$VER" -n $NS --wait --timeout 10m >/dev/null || exit 4
"${H[@]}" install oasgen-provider "$OASGEN_CHART" --version "$VER" -n $NS --wait --timeout 15m >/dev/null || exit 4
"${H[@]}" install github-provider-kog "$W/chart" -n $NS --set "kinds={Issue,Milestone,Label}" --set githubBaseUrl=$BASE --wait --timeout 10m >/dev/null || exit 4
for i in $(seq 1 60); do n=$("${K[@]}" -n $NS get deploy -o json | python3 -I -c 'import json,sys; print(sum(1 for x in json.load(sys.stdin)["items"] if x["metadata"]["name"].startswith("github-provider-kog-") and x["metadata"]["name"].endswith("-controller") and any(c["type"]=="Available" and c["status"]=="True" for c in x.get("status",{}).get("conditions",[]))))'); [ "$n" = 3 ] && break; sleep 10; done
echo "  controllers Available: $n (want 3)"; [ "$n" = 3 ] || exit 5
for k in issue milestone label; do "${K[@]}" -n $NS get deploy "github-provider-kog-$k-controller" >/dev/null || { echo "REFUSE: deploy github-provider-kog-$k-controller not found"; exit 5; }; done
# safety check before any CR: every RestDefinition must carry the unresolvable base URL
s=$("${K[@]}" -n $NS get restdefinitions -o json | python3 -I -c 'import json,sys; r=json.load(sys.stdin)["items"]; print(len(r), sorted({x["spec"].get("serverURL") or "none" for x in r}))')
echo "  RestDefinitions, serverURL values: $s"; [ "$s" = "3 ['https://github.invalid']" ] || { echo "REFUSE: base URL not on all 3"; exit 6; }
"${K[@]}" -n $NS create secret generic gh-token --from-literal=token=dummy-not-a-credential >/dev/null
for k in Issue Label; do printf 'apiVersion: github.krateo.io/v1alpha1\nkind: %sConfiguration\nmetadata: {name: cfg, namespace: %s}\nspec: {authentication: {bearer: {tokenRef: {name: gh-token, namespace: %s, key: token}}}}\n---\n' $k $NS $NS; done | "${K[@]}" apply -f - >/dev/null || exit 4
# Milestone: the referenced Secret lives in a namespace that does not exist, so oasgen can write no read grant for it
printf 'apiVersion: github.krateo.io/v1alpha1\nkind: MilestoneConfiguration\nmetadata: {name: cfg, namespace: %s}\nspec: {authentication: {bearer: {tokenRef: {name: locked, namespace: unans-nogrant, key: token}}}}\n' $NS | "${K[@]}" apply -f - >/dev/null || exit 4
SA_issue=$("${K[@]}" -n $NS get deploy github-provider-kog-issue-controller -o jsonpath='{.spec.template.spec.serviceAccountName}')
SA_milestone=$("${K[@]}" -n $NS get deploy github-provider-kog-milestone-controller -o jsonpath='{.spec.template.spec.serviceAccountName}')
[ -n "$SA_issue" ] && [ -n "$SA_milestone" ] || { echo "STOP: service accounts not found"; exit 7; }
echo "  issue SA $SA_issue, milestone SA $SA_milestone"
ci(){ "${K[@]}" auth can-i get "secret/$1" -n "$2" --as="system:serviceaccount:$NS:$3" 2>/dev/null; }
: > "$OUT/forbidden.txt"
okI=; for i in $(seq 1 60); do [ "$(ci gh-token $NS $SA_issue)" = yes ] && { okI=1; break; }; sleep 5; done
[ -n "$okI" ] || { echo "STOP: Issue SA never gained read on gh-token in 5 min"; exit 7; }
sleep 20   # let any grant for the Milestone settle, then confirm it stays denied
MI=$(ci locked unans-nogrant $SA_milestone); MI2=$(ci gh-token $NS $SA_milestone)
echo "can-i issue SA get secret: yes" >> "$OUT/forbidden.txt"
echo "can-i milestone SA get secret: $MI (locked in unans-nogrant); milestone SA on gh-token in $NS: $MI2" >> "$OUT/forbidden.txt"
cat "$OUT/forbidden.txt"
[ "$MI" = no ] || { echo "STOP: could not construct a Forbidden for the Milestone arm (can-i = $MI)"; exit 7; }
P=$(python3 -I -c 'import time; print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 1200)))')   # marker: 20 minutes in the past, RFC3339 UTC, computed now
echo "  marker value used: $P"; echo "marker=$P" > "$OUT/meta.txt"
cr(){ printf 'apiVersion: github.krateo.io/v2022-11-28\nkind: %s\nmetadata:\n  name: %s\n  namespace: %s\n  finalizers: [composition.krateo.io/finalizer]\n  annotations: {krateo.io/external-create-pending: "%s"}\nspec:\n  configurationRef: {name: cfg}\n  owner: nobody\n  repo: nothing\n%s\n---\n' "$1" "$2" $NS "$P" "$3"; }
{ cr Issue u-issue '  title: t'; cr Milestone u-milestone '  title: t'; cr Label u-label $'  name: l\n  color: "0e8a16"'; } > "$OUT/crs.yaml"
echo "apply_t=$(now)" >> "$OUT/meta.txt"
"${K[@]}" apply -f "$OUT/crs.yaml" || exit 4
ANN(){ "${K[@]}" -n $NS get issues.github.krateo.io,milestones.github.krateo.io,labels.github.krateo.io -o json | python3 -I "$here/analyze.py" ann "$1" "$2" | tee -a "$OUT/precond.txt"; }
echo "== annotations after apply"; ANN after-apply check
R_issue=issues.github.krateo.io; R_milestone=milestones.github.krateo.io; R_label=labels.github.krateo.io
N_issue=u-issue; N_milestone=u-milestone; N_label=u-label; KIND_issue=Issue; KIND_milestone=Milestone; KIND_label=Label
# one snap of one CR: obj -> record; NotFound in stderr -> gone; any other error -> err (NOT gone)
snap1(){ # phase kind-lower
  local ph=$1 k=$2 r n t e; eval "r=\$R_$k; n=\$N_$k"; t=$(now)
  if o=$("${K[@]}" -n $NS get "$r" "$n" -o json 2>"$OUT/.err"); then printf '%s' "$o" | python3 -I "$here/analyze.py" rec "$ph" "$t" "$n" "$(eval echo \$KIND_$k)" obj >> "$OUT/snaps.jsonl"
  else e=$(cat "$OUT/.err"); if printf '%s' "$e" | /usr/bin/grep -q NotFound; then echo | python3 -I "$here/analyze.py" rec "$ph" "$t" "$n" "$(eval echo \$KIND_$k)" gone >> "$OUT/snaps.jsonl"
    else echo "[$(ts)] get error $n (not counted as gone): $e"; printf '%s' "$e" | python3 -I "$here/analyze.py" rec "$ph" "$t" "$n" "$(eval echo \$KIND_$k)" err >> "$OUT/snaps.jsonl"; fi; fi; }
save(){ # stage: controller logs (timestamped) + events
  for k in issue milestone label; do "${K[@]}" -n $NS logs "deploy/github-provider-kog-$k-controller" --tail=-1 --timestamps > "$OUT/rdc-$1-$k.log" 2>&1; done
  "${K[@]}" -n $NS get events -o json > "$OUT/events-$1.json" 2>"$OUT/events-$1.err"; }
# ---- PHASE 1
echo "== waiting up to 4 min for a Forbidden on the Milestone credential read (controller log or CR status)"
seen=
for i in $(seq 1 24); do
  l=$("${K[@]}" -n $NS logs deploy/github-provider-kog-milestone-controller --tail=-1 2>&1 | /usr/bin/grep -i forbidden | /usr/bin/grep -i secret | head -1 | cut -c1-500)
  [ -n "$l" ] && { echo "FORBIDDEN-SEEN source=controller-log" >> "$OUT/forbidden.txt"; echo "FORBIDDEN-LOG-LINE $l" >> "$OUT/forbidden.txt"; seen=1; break; }
  c=$("${K[@]}" -n $NS get $R_milestone $N_milestone -o json 2>/dev/null | python3 -I -c 'import json,re,sys
o=json.load(sys.stdin); t=json.dumps(o.get("status") or {})
m=re.search(r"[^\"]*[Ff]orbidden[^\"]*", t); print(m.group(0)[:400] if m else "")')
  [ -n "$c" ] && { echo "FORBIDDEN-SEEN source=cr-status" >> "$OUT/forbidden.txt"; echo "FORBIDDEN-STATUS $c" >> "$OUT/forbidden.txt"; seen=1; break; }
  sleep 10; done
tail -3 "$OUT/forbidden.txt"
if [ -z "$seen" ]; then
  if [ "$MODE" = before ]; then echo "STOP: no Forbidden for the Milestone credential read within 4 min on BEFORE"; exit 7
  else echo "  note: no Forbidden seen on AFTER (credential may no longer be read); can-i 'no' is the evidence"; fi; fi
# assertion (oasgen getter.go processConfigurationRef): an absent configurationRef returns early and never reaches the credential step
cref=$("${K[@]}" -n $NS get $R_milestone $N_milestone -o jsonpath='{.spec.configurationRef.name}')
ctok=$("${K[@]}" -n $NS get milestoneconfigurations.github.krateo.io "$cref" -o jsonpath='{.spec.authentication.bearer.tokenRef.name}/{.spec.authentication.bearer.tokenRef.namespace}' 2>/dev/null)
echo "milestone configurationRef=$cref tokenRef=$ctok" | tee -a "$OUT/forbidden.txt"
{ [ -n "$cref" ] && [ -n "${ctok%/}" ] && [ "$ctok" != "/" ]; } || { echo "STOP: Milestone CR lacks configurationRef or its Configuration lacks tokenRef: arm would measure nothing"; exit 7; }
echo "== annotations right before phase 1"; ANN pre-phase1 check
P1=$(now); echo "phase1_start=$P1" >> "$OUT/meta.txt"; echo "== [$(ts)] phase 1: snap every 15 s for 8 min"
while :; do for k in issue milestone label; do snap1 p1 $k; done
  python3 -I -c 'import sys,time; sys.exit(0 if time.time()-float(sys.argv[1])>=480 else 1)' "$P1" && break; sleep 15; done
echo "   phase 1 done [$(ts)]"; echo "== annotations at end of phase 1"; ANN end-p1 print; save p1
# ---- PHASE 2
"${K[@]}" -n $NS delete $R_issue/u-issue $R_milestone/u-milestone $R_label/u-label --wait=false
TD=$(now); echo "delete_t=$TD" >> "$OUT/meta.txt"; echo "== [$(ts)] phase 2: delete issued, poll every 10 s for 300 s"
GONE_issue=; GONE_milestone=; GONE_label=
while :; do for k in issue milestone label; do
    g=$(eval echo \$GONE_$k); [ -n "$g" ] && continue
    snap1 p2 $k; /usr/bin/tail -1 "$OUT/snaps.jsonl" | /usr/bin/grep -q '"present": false' && eval "GONE_$k=1"; done
  python3 -I -c 'import sys,time; sys.exit(0 if time.time()-float(sys.argv[1])>=300 else 1)' "$TD" && break; sleep 10; done
echo "   phase 2 done [$(ts)]"; save final
echo "== [$(ts)] SUMMARY"
# analyze.py prints the EXPECT lines and a final RESULT line, and exits non-zero unless every expectation passed
python3 -I "$here/analyze.py" report "$OUT" "$MODE" > "$OUT/summary.txt"; arc=$?
cat "$OUT/summary.txt"
echo "[$(ts)] done"
exit "$arc"

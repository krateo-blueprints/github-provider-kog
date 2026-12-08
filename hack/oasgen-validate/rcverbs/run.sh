#!/usr/bin/env bash
# rcverbs: how oasgen-provider treats verbs a kind does NOT declare, and the drift latch, on this chart (oasgen
# krateo-platformops/oasgen-provider#1044 VerbDeclarer, #1046, #1050, #1052, #1053, #1064, #1066 and the applied-spec digest).
# One kind cluster (the caller's), a FAKE GitHub (fake.py, run as a pod), the chart rendered from the checkout with the kinds
# Autolink, Issue, Label, DeployKey, RepoContent and Workflow. No real GitHub, no real credential: the Secret holds the literal
# dummy-not-a-credential. Eleven CRs are driven through a 960 s phase 1 (snapshot every 15 s), a 300 s phase 2 (a spec edit on
# five CRs plus a delete) and an arm-8 tail; every Ready/Synced state, event, controller log and fake request is captured and
# judged by analyze.py (67 EXPECT lines on oasgen 1.11.0; the set is chosen by version column).
#
# usage: run.sh <1.7.0 | 1.8.0-rc.N (N >= 1) | 1.8.0 | 1.8.2-rc.N | X.Y.Z >= 1.8.1> --context kind-<name> [--root <repo root>] [--out <dir>]
# env FIX1052=0|1 (default 0) selects the arm-5 column for a version that carries the #1052 fix before 1.8.1 (not needed for >= 1.8.1).
# Exit 0 only if every expectation passes; output ends with a RESULT line.
#
# ARMS
#  1. Autolink al-1 (verbs create/get/delete, NO update). The fake's GET always returns a different url_template, so compareScope
#     fullSpec reports drift on every pass. From the VerbDeclarer versions the CR must be Ready=True/UpdateNotDeclared and must
#     never latch DriftNotConverging; 1.7.0 treated the missing update as success and latched. Phase 2 edits spec.url_template.
#  2. Issue is-1 (NO delete verb). Ready with status.number; deleting it is released at once with one Warning DeleteNotDeclared,
#     and the fake sees 0 DELETE requests.
#  3. Label lb-1 (control, declares update): GET shows drift until the first PATCH, so updates still flow.
#  4. Label lb-2 (latch control): the fake accepts every PATCH but GET keeps the old colour, so the drift latch must still fire
#     for a kind that declares update (4 PATCHes, 5 counted checks, one DriftNotConverging event); LC0..LC5 read the budget from
#     the Ready message, the drift-repeats annotation and the event text.
#  5. Labels lb-3 / lb-4 (converging fakes): lb-3 settles on its own, lb-4 discards PATCHes while settling. A post-write
#     confirmation Observe must not spend the drift budget (#1052).
#  6. DeployKey dk-1 (NO update verb, compareScope identifiersAndStatus): an edit of a non-identifier field is reported as
#     Ready=False/SpecChangeNoUpdateVerb on >= 1.8.1 (#1050), with no PATCH/PUT sent.
#  7. RepoContent rc-content / rc-msg and Workflow wf-1 (1.8.2 column): an edit is sent exactly once and does not mark the CR
#     unready; Normal event counts per Label are consistent (#1066).
#  8. RepoContent rc-down: edited while the repocontent controller (and oasgen-provider) is scaled to 0, then observed over
#     >= 2 resyncs. The edit made while the controller was down must neither be reported nor silently adopted into the
#     applied-spec digest annotation; a later content edit sends one PUT and the digest then follows.
# Empty or unreadable captures print INSTRUMENT FAILED and are never read as zero.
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
OUT="${OUT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/rcverbs}"
mkdir -p "$OUT"
CTX="$context"; NS=krateo-system
CRD_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider-crds"
OASGEN_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider"
# python:3.12-alpine, multi-arch index digest; the fake only needs the stdlib
FAKE_IMAGE="docker.io/library/python:3.12-alpine@sha256:c5ba3deef00c7758561a0f03c26f44f10589263d40e732b8748e0d1f38f6dd89"
# a failed instrument is recorded as well as printed, so the final verdict cannot miss it
ifail(){ echo "$*"; echo "$*" >> "$OUT/instrument-failed.txt"; }

FIX1052=${FIX1052:-0}; [[ "$FIX1052" =~ ^[01]$ ]] || { echo "REFUSE: FIX1052 must be 0 or 1 (got '$FIX1052')"; exit 2; }; export FIX1052
vok=
if [[ "$VER" =~ ^(1\.7\.0|1\.8\.0|1\.8\.0-rc\.[1-9][0-9]*)$ ]]; then vok=1
elif [[ "$VER" =~ ^1\.8\.2-rc\.[1-9][0-9]*$ ]]; then vok=1   # 1.8.2-rc.N is column 182
elif [[ "$VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then lo=$(printf '%s\n' 1.8.1 "$VER" | sort -V | sed -n 1p); [ "$lo" = 1.8.1 ] && vok=1; fi   # plain X.Y.Z >= 1.8.1 (sed reads all input: no SIGPIPE under pipefail)
[ -n "$vok" ] || { echo "REFUSE: version must be 1.7.0, 1.8.0-rc.N (N>=1), 1.8.0, 1.8.2-rc.N (N>=1) or X.Y.Z >= 1.8.1 (got '${VER}')"; exit 2; }
K=(kubectl --context "$CTX" --request-timeout=60s); H=(helm --kube-context "$CTX")
FAKEURL=http://fake.krateo-system.svc.cluster.local:8080
ts(){ date -u +%FT%TZ; }
now(){ python3 -I -c 'import time; print("%.3f" % time.time())'; }
[ -f "$here/analyze.py" ] && [ -f "$here/fake.py" ] || { echo "REFUSE: analyze.py or fake.py missing in $here"; exit 2; }
rm -f "$OUT/instrument-failed.txt"

if "${K[@]}" get crd restdefinitions.ogen.krateo.io >/dev/null 2>&1; then
  echo "exit 2: restdefinitions.ogen.krateo.io already exists in $CTX; this harness needs a kind cluster without oasgen-provider" >&2; exit 2
fi

W=$(mktemp -d); WD=
NODE="${CTX#kind-}-control-plane"
# post-mortem of the kind node (best effort; the workflow's kind cluster is removed with the runner)
diag(){ echo "[$(ts)] diag -> $OUT/diag-*"
  docker inspect -f '{{json .State}}' "$NODE" > "$OUT/diag-state.json" 2>&1 || true
  docker exec "$NODE" crictl ps -a > "$OUT/diag-crictl.txt" 2>&1 || true
  docker exec "$NODE" sh -c 'journalctl -u kubelet --no-pager | tail -300' > "$OUT/diag-kubelet.txt" 2>&1 || true
  docker exec "$NODE" sh -c 'dmesg 2>/dev/null | tail -80; echo; free -m; echo; df -h / /var' > "$OUT/diag-node.txt" 2>&1 || true
  echo "  state: $(jq -c '{Status,Running,OOMKilled,ExitCode,StartedAt,FinishedAt,Error}' "$OUT/diag-state.json" 2>/dev/null)"; }
cleanup(){ echo "[$(ts)] cleanup"; [ -n "$WD" ] && kill "$WD" 2>/dev/null
  diag
  rm -rf "${W:?}"; }
trap cleanup EXIT; trap 'echo interrupted; exit 130' INT TERM
cp -R "$root/chart" "$W/chart"
sed -i.bak -e "s/CHART_VERSION/0.0.0-main/g" -e "s/APP_VERSION/0.0.0-main/g" "$W/chart/Chart.yaml"; rm -f "$W/chart/Chart.yaml.bak"
echo "[$(ts)] oasgen $VER + github-provider-kog $(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo unknown), kinds Autolink Issue Label DeployKey RepoContent Workflow, base $FAKEURL; out $OUT"
( while :; do r=$(kubectl --context "$CTX" --request-timeout=5s get --raw /readyz 2>&1 | tr '\n' ' ' | cut -c1-120)
    st=$(docker inspect -f '{{.State.Status}} oom={{.State.OOMKilled}} restarts={{.RestartCount}}' "$NODE" 2>&1)
    echo "$(date -u +%FT%TZ) readyz=[$r] node=[$st]"; sleep 10; done ) > "$OUT/watchdog.log" 2>&1 &
WD=$!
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
marker(){ fx wget -q -T 5 -O /dev/null "http://127.0.0.1:8080/_marker/$1" 2>/dev/null || echo "[$(ts)] !!! FAKE UNRESPONSIVE at marker $1: counts after this are NOT valid"; }
marker probe; "${K[@]}" -n $NS logs deploy/fake --tail=-1 | has ' /_marker/probe 200 ' || { ifail "INSTRUMENT FAILED: marker not in fake log"; exit 4; }
echo "[$(ts)] fake up, marker probe present"
"${K[@]}" -n $NS create secret generic gh-token --from-literal=token=dummy-not-a-credential >/dev/null || exit 4
"${H[@]}" install github-provider-kog "$W/chart" -n $NS --set 'kinds={Autolink,Issue,Label,DeployKey,RepoContent,Workflow}' --set githubBaseUrl=$FAKEURL --wait --timeout 10m >"$OUT/helm.log" 2>&1 || { echo "helm install failed"; tail -20 "$OUT/helm.log"; exit 4; }
for k in autolink issue label deploykey repocontent workflow; do s=; for i in $(seq 1 45); do
    s=$("${K[@]}" -n $NS get restdefinition github-provider-kog-$k -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null); [ "$s" = True ] && break; sleep 20; done
  echo "[$(ts)] RD $k Ready=$s"; [ "$s" = True ] || exit 5
  "${K[@]}" -n $NS rollout status deploy/github-provider-kog-$k-controller --timeout=5m >/dev/null || exit 5; done
# safety: every RD must carry the fake URL
s=$("${K[@]}" -n $NS get restdefinitions -o json | python3 -I -c 'import json,sys; r=json.load(sys.stdin)["items"]; print(len(r), sorted({x["spec"].get("serverURL") or "none" for x in r}))')
echo "  RestDefinitions, serverURL values: $s"; [ "$s" = "6 ['$FAKEURL']" ] || { echo "REFUSE: base URL not the fake on all 6"; exit 6; }
# running controller pods: image and imageID, once (pods.json holds no Secret values)
"${K[@]}" -n $NS get pods -o json > "$OUT/pods.json" 2>"$OUT/pods.err"
python3 -I -c '
import json,sys
p=json.load(open(sys.argv[1]))["items"]; n=0
for x in p:
    nm=x["metadata"]["name"]
    if not nm.startswith(("github-provider-kog-","oasgen-provider")): continue
    for c in (x.get("status") or {}).get("containerStatuses",[]):
        n+=1; print("  POD %s %s image=%s imageID=%s"%(nm,c["name"],c.get("image"),c.get("imageID")))
print("  containers listed: %d"%n)
if n==0: print("INSTRUMENT FAILED: no pod container statuses captured")' "$OUT/pods.json"
# Configurations, then wait until each controller SA can read the token Secret
for k in Autolink Issue Label DeployKey RepoContent Workflow; do printf 'apiVersion: github.krateo.io/v1alpha1\nkind: %sConfiguration\nmetadata: {name: cfg, namespace: %s}\nspec: {authentication: {bearer: {tokenRef: {name: gh-token, namespace: %s, key: token}}}}\n---\n' $k $NS $NS; done | "${K[@]}" apply -f - >/dev/null || exit 4
for k in autolink issue label deploykey repocontent workflow; do
  sa=$("${K[@]}" -n $NS get deploy github-provider-kog-$k-controller -o jsonpath='{.spec.template.spec.serviceAccountName}'); okc=
  for i in $(seq 1 60); do [ "$("${K[@]}" auth can-i get secret/gh-token -n $NS --as=system:serviceaccount:$NS:$sa 2>/dev/null)" = yes ] && { okc=1; break; }; sleep 5; done
  [ -n "$okc" ] || { echo "STOP: $k SA never gained read on gh-token"; exit 7; }; done
echo "[$(ts)] controllers can read the token Secret"
VA=$("${K[@]}" get crd autolinks.github.krateo.io -o jsonpath='{.spec.versions[0].name}')
VI=$("${K[@]}" get crd issues.github.krateo.io -o jsonpath='{.spec.versions[0].name}')
VL=$("${K[@]}" get crd labels.github.krateo.io -o jsonpath='{.spec.versions[0].name}')
VD=$("${K[@]}" get crd deploykeys.github.krateo.io -o jsonpath='{.spec.versions[0].name}')
VR=$("${K[@]}" get crd repocontents.github.krateo.io -o jsonpath='{.spec.versions[0].name}')
VW=$("${K[@]}" get crd workflows.github.krateo.io -o jsonpath='{.spec.versions[0].name}')
{ [ -n "$VA" ] && [ -n "$VI" ] && [ -n "$VL" ] && [ -n "$VD" ] && [ -n "$VR" ] && [ -n "$VW" ]; } || { echo "STOP: a CRD is missing (autolinks/issues/labels/deploykeys/repocontents/workflows)"; exit 7; }
R_al=autolinks.github.krateo.io; R_is=issues.github.krateo.io; R_lb=labels.github.krateo.io
R_lb2=labels.github.krateo.io; R_lb3=labels.github.krateo.io; R_lb4=labels.github.krateo.io; N_lb3=lb-3; N_lb4=lb-4; KIND_lb3=Label; KIND_lb4=Label; N_al=al-1; N_is=is-1; N_lb=lb-1; N_lb2=lb-2; KIND_al=Autolink; KIND_is=Issue; KIND_lb=Label; KIND_lb2=Label
R_dk=deploykeys.github.krateo.io; N_dk=dk-1; KIND_dk=DeployKey
R_rc=repocontents.github.krateo.io; N_rc=rc-content; KIND_rc=RepoContent; R_rm=repocontents.github.krateo.io; N_rm=rc-msg; KIND_rm=RepoContent; R_wf=workflows.github.krateo.io; N_wf=wf-1; KIND_wf=Workflow
R_rd=repocontents.github.krateo.io; N_rd=rc-down; KIND_rd=RepoContent   # arm 8
fx wget -q -T 5 -O /dev/null http://127.0.0.1:8080/_reset
snap1(){ # phase k
  local ph=$1 k=$2 r n t e; eval "r=\$R_$k; n=\$N_$k"; t=$(now)
  if o=$("${K[@]}" -n $NS get "$r" "$n" -o json 2>"$OUT/.err"); then printf '%s' "$o" | python3 -I "$here/analyze.py" rec "$ph" "$t" "$n" "$(eval echo \$KIND_$k)" obj >> "$OUT/snaps.jsonl"
  else e=$(cat "$OUT/.err"); if printf '%s' "$e" | has NotFound; then echo | python3 -I "$here/analyze.py" rec "$ph" "$t" "$n" "$(eval echo \$KIND_$k)" gone >> "$OUT/snaps.jsonl"
    else echo "[$(ts)] get error $n (not counted as gone): $e"; printf '%s' "$e" | python3 -I "$here/analyze.py" rec "$ph" "$t" "$n" "$(eval echo \$KIND_$k)" err >> "$OUT/snaps.jsonl"; fi; fi; }
line(){ /usr/bin/tail -1 "$OUT/snaps.jsonl" | python3 -I -c 'import json,sys; r=json.loads(sys.stdin.read()); print("[%s] %s present=%s Ready=%s Synced=%s gen=%s number=%s" % (sys.argv[1], r["name"], r.get("present"), r.get("ready"), r.get("synced"), r.get("gen"), r.get("number")))' "$(ts)"; }
save(){ for k in autolink issue label deploykey repocontent workflow; do "${K[@]}" -n $NS logs "deploy/github-provider-kog-$k-controller" --tail=-1 --timestamps > "$OUT/rdc-$1-$k.log" 2>&1; done
  "${K[@]}" -n $NS get events -o json > "$OUT/events-$1.json" 2>"$OUT/events-$1.err"
  "${K[@]}" -n $NS logs deploy/fake --tail=-1 > "$OUT/fake-$1.log" 2>&1; [ -s "$OUT/fake-$1.log" ] || ifail "INSTRUMENT FAILED: fake-$1.log empty"; }
# ---- apply
marker apply
{ printf 'apiVersion: github.krateo.io/%s\nkind: Autolink\nmetadata: {name: al-1, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, key_prefix: "TICKET-", url_template: "https://jira.example.com/browse/TICKET-<num>"}\n---\n' "$VA" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: Issue\nmetadata: {name: is-1, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, title: probe-issue}\n---\n' "$VI" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: Label\nmetadata: {name: lb-1, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, name: kog-label, color: "0e8a16", description: probe}\n---\n' "$VL" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: Label\nmetadata: {name: lb-2, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, name: kog-label-2, color: "00ff00", description: probe}\n---\n' "$VL" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: Label\nmetadata: {name: lb-3, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, name: kog-label-3, color: "00ff00", description: probe}\n---\n' "$VL" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: Label\nmetadata: {name: lb-4, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, name: kog-label-4, color: "00ff00", description: probe}\n---\n' "$VL" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: DeployKey\nmetadata: {name: dk-1, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, title: kog-dk, key: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKogTestKeyNotReal kog@example", read_only: true}\n---\n' "$VD" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: RepoContent\nmetadata: {name: rc-content, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, path: "kog/content.txt", message: "kog create content", content: "aGVsbG8gY29udGVudAo="}\n---\n' "$VR" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: RepoContent\nmetadata: {name: rc-msg, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, path: "kog/msg.txt", message: "kog create msg", content: "aGVsbG8gbXNnCg=="}\n---\n' "$VR" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: Workflow\nmetadata: {name: wf-1, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, workflow_id: "1001"}\n---\n' "$VW" $NS
  printf 'apiVersion: github.krateo.io/%s\nkind: RepoContent\nmetadata: {name: rc-down, namespace: %s}\nspec: {configurationRef: {name: cfg}, owner: nobody, repo: nothing, path: "kog/down.txt", message: "kog create down", content: "aGVsbG8gZG93bgo="}\n' "$VR" $NS; } > "$OUT/crs.yaml"
echo "apply_t=$(now)" > "$OUT/meta.txt"; echo "version=$VER" >> "$OUT/meta.txt"; echo "fix1052=$FIX1052" >> "$OUT/meta.txt"; echo "arm6=dk-1" >> "$OUT/meta.txt"; echo "arm7=rc-content,rc-msg,wf-1" >> "$OUT/meta.txt"; echo "arm8=rc-down" >> "$OUT/meta.txt"
"${K[@]}" apply -f "$OUT/crs.yaml" || exit 4
# ---- PHASE 1: 960 s (arm 5: >= 900 s after the lb-4 apply, see header), snap every 15 s
A0=$(/usr/bin/awk -F= '/^apply_t=/{print $2}' "$OUT/meta.txt"); echo "== [$(ts)] phase 1: 960 s, snap every 15 s"
while :; do for k in al is lb lb2 lb3 lb4 dk rc rm wf rd; do snap1 p1 $k; done; line
  python3 -I -c 'import sys,time; sys.exit(0 if time.time()-float(sys.argv[1])>=960 else 1)' "$A0" && break; sleep 15; done
echo "p1_end_t=$(now)" >> "$OUT/meta.txt"; marker p1end; save p1; echo "   phase 1 done [$(ts)]"
# ---- PHASE 2: spec edit on the Autolink + delete of the Issue, 300 s, snap every 10 s
marker p2
echo "edit_t=$(now)" >> "$OUT/meta.txt"
"${K[@]}" -n $NS patch $R_al al-1 --type=merge -p '{"spec":{"url_template":"https://jira.example.com/browse/EDITED-<num>"}}' || echo "!!! spec edit FAILED"
"${K[@]}" -n $NS patch $R_dk dk-1 --type=merge -p '{"spec":{"title":"kog-dk-edited"}}' || echo "!!! dk-1 spec edit FAILED"
"${K[@]}" -n $NS patch $R_rc rc-content --type=merge -p '{"spec":{"content":"ZWRpdGVkIGNvbnRlbnQK"}}' || echo "!!! rc-content edit FAILED"
"${K[@]}" -n $NS patch $R_rm rc-msg --type=merge -p '{"spec":{"message":"kog edited message"}}' || echo "!!! rc-msg edit FAILED"
"${K[@]}" -n $NS patch $R_wf wf-1 --type=merge -p '{"spec":{"workflow_id":"1002"}}' || echo "!!! wf-1 edit FAILED"
"${K[@]}" -n $NS delete $R_is is-1 --wait=false || echo "!!! issue delete FAILED"
TD=$(now); echo "delete_t=$TD" >> "$OUT/meta.txt"; echo "== [$(ts)] phase 2: edit + delete issued, poll every 10 s for 300 s"
GONE=
while :; do snap1 p2 al; snap1 p2 lb; snap1 p2 lb2; snap1 p2 lb3; snap1 p2 lb4; snap1 p2 dk; snap1 p2 rc; snap1 p2 rm; snap1 p2 wf; line
  if [ -z "$GONE" ]; then snap1 p2 is; line; /usr/bin/tail -1 "$OUT/snaps.jsonl" | has '"present": false' && { GONE=1; echo "   issue gone at [$(ts)]"; }; fi
  python3 -I -c 'import sys,time; sys.exit(0 if time.time()-float(sys.argv[1])>=300 else 1)' "$TD" && break; sleep 10; done
marker end; save final; echo "   phase 2 done [$(ts)]"
# ---- ARM 8 (phase 2b): rc-down edited while the repocontent controller is down (header: ARM 8). Nothing here touches the earlier captures.
# 2026-12-02 (arm8b): oasgen's Deployment apply does NOT preserve spec.replicas (deploy.go:446, kube/options.go:55-57: a kubectl scale is overwritten on the
#   next reconcile), so oasgen-provider is paused FIRST, then the repocontent controller is scaled to 0, edited, and brought back BEFORE oasgen-provider.
RCD=github-provider-kog-repocontent-controller
a8set(){ echo "$1" >> "$OUT/meta.txt"; }
a8sel(){ # deploy -> "selector replicas" ("" on failure)
  "${K[@]}" -n $NS get deploy "$1" -o json 2>/dev/null | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(",".join("%s=%s"%kv for kv in sorted(d["spec"]["selector"]["matchLabels"].items())), d["spec"].get("replicas", 1))' 2>/dev/null; }
a8pods(){ local o; o=$("${K[@]}" -n $NS get pods -l "$1" -o name 2>/dev/null) || { echo err; return; }; printf '%s' "$o" | /usr/bin/awk 'NF{n++} END{print n+0}'; }   # includes Terminating pods; kubectl failure prints err (never read as 0)
a8uid(){ "${K[@]}" -n $NS get pods -l "$1" -o jsonpath='{range .items[*]}{.metadata.uid}{" "}{end}' 2>/dev/null; }
a8wait0(){ local i n=; for i in $(seq 1 24); do n=$(a8pods "$1"); [ "$n" = 0 ] && return 0; sleep 5; done; return 1; }   # selector; <= 120 s
a8restore(){ # EXIT/INT/TERM trap while arm 8 is active: put both Deployments back to their recorded replica counts
  [ -n "${A8ARMED:-}" ] || return 0; A8ARMED=
  echo "[$(ts)] arm 8 restore: $RCD=$A8REP $OGD=$A8OREP"
  [ -n "${A8REP:-}" ] && "${K[@]}" -n $NS scale deploy/$RCD --replicas=$A8REP >/dev/null 2>&1
  [ -n "${A8OREP:-}" ] && [ -n "${OGD:-}" ] && "${K[@]}" -n $NS scale deploy/$OGD --replicas=$A8OREP >/dev/null 2>&1; return 0; }
a8obs(){ # phase seconds: snap rc-down every 15 s for >= seconds
  local ph=$1 sec=$2 t0; t0=$(now)
  while :; do snap1 $ph rd; line; python3 -I -c 'import sys,time; sys.exit(0 if time.time()-float(sys.argv[1])>=float(sys.argv[2]) else 1)' "$t0" "$sec" && break; sleep 15; done; }
arm8(){
  local x; x=$(a8sel $RCD); A8SEL=${x% *}; A8REP=${x##* }
  OGD=$("${K[@]}" -n $NS get deploy -o json 2>/dev/null | python3 -I -c 'import json,sys; n=[d["metadata"]["name"] for d in json.load(sys.stdin)["items"] if d["metadata"]["name"].startswith("oasgen-provider")]; print(n[0] if len(n)==1 else "")')
  x=; [ -n "$OGD" ] && x=$(a8sel "$OGD"); A8OSEL=${x% *}; A8OREP=${x##* }
  if [ -z "$A8SEL" ] || ! [[ "$A8REP" =~ ^[0-9]+$ ]] || [ "$A8REP" -lt 1 ] || [ -z "$OGD" ] || [ -z "$A8OSEL" ] || ! [[ "$A8OREP" =~ ^[0-9]+$ ]] || [ "$A8OREP" -lt 1 ]; then
    ifail "INSTRUMENT FAILED: arm 8 cannot read deployments (rc '$A8SEL' '$A8REP'; oasgen-provider '$OGD' '$A8OSEL' '$A8OREP')"; a8set "p8_status=nodeploy"; A8REP=; A8OREP=; return; fi
  echo "== [$(ts)] arm 8: $RCD ($A8SEL) replicas $A8REP; $OGD ($A8OSEL) replicas $A8OREP"; a8set "p8_deploy=$RCD"; a8set "p8_replicas=$A8REP"; a8set "p8_oasgen_deploy=$OGD"; a8set "p8_oasgen_replicas=$A8OREP"
  A8ARMED=1; trap 'a8restore; cleanup' EXIT; trap 'echo interrupted; exit 130' INT TERM
  marker p8pre; snap1 p8pre rd; line; a8set "p8_pre_t=$(now)"; a8set "p8_uid_pre=$(a8uid "$A8SEL" | tr ' ' ',')"
  # 2. pause oasgen-provider first, so it cannot scale the controller back
  "${K[@]}" -n $NS scale deploy/$OGD --replicas=0 >/dev/null || { ifail "INSTRUMENT FAILED: scale oasgen-provider to 0 failed"; a8set "p8_status=ogscale0failed"; a8restore; return; }
  a8wait0 "$A8OSEL" || { ifail "INSTRUMENT FAILED: $OGD still has pods after 120 s"; a8set "p8_status=ognotdown"; a8restore; return; }
  # 3. then the repocontent controller
  "${K[@]}" -n $NS scale deploy/$RCD --replicas=0 >/dev/null || { ifail "INSTRUMENT FAILED: scale to 0 failed"; a8set "p8_status=scale0failed"; a8restore; return; }
  a8wait0 "$A8SEL" || { ifail "INSTRUMENT FAILED: $RCD still has pods after 120 s"; a8set "p8_status=notdown"; a8restore; return; }
  echo "   [$(ts)] 0 pods (oasgen-provider and $RCD)"; marker p8edit; a8set "p8_edit_t=$(now)"
  # 4. edit, then re-check BOTH
  "${K[@]}" -n $NS patch $R_rd rc-down --type=merge -p '{"spec":{"message":"kog edited while down"}}' || echo "!!! rc-down message edit FAILED"
  local n1 n2 r1 r2; n1=$(a8pods "$A8SEL"); n2=$(a8pods "$A8OSEL"); r1=$("${K[@]}" -n $NS get deploy $RCD -o jsonpath='{.spec.replicas}' 2>/dev/null); r2=$("${K[@]}" -n $NS get deploy $OGD -o jsonpath='{.spec.replicas}' 2>/dev/null)
  if [ "$n1" = 0 ] && [ "$n2" = 0 ] && [ "$r1" = 0 ] && [ "$r2" = 0 ]; then a8set "p8_down_ok=1"; else a8set "p8_down_ok=0"; ifail "INSTRUMENT FAILED: not provably down at the edit (rc pods $n1 replicas $r1; oasgen pods $n2 replicas $r2)"; fi
  snap1 p8down rd; line
  # 5. repocontent controller back first
  "${K[@]}" -n $NS scale deploy/$RCD --replicas=$A8REP >/dev/null || { ifail "INSTRUMENT FAILED: scale up failed"; a8set "p8_status=scaleupfailed"; a8restore; return; }
  if "${K[@]}" -n $NS rollout status deploy/$RCD --timeout=180s >/dev/null; then a8set "p8_up_ok=1"; else a8set "p8_up_ok=0"; ifail "INSTRUMENT FAILED: $RCD not Available within 180 s"; snap1 p8up rd; a8restore; return; fi
  a8set "p8_up_t=$(now)"; marker p8up; a8set "p8_uid_a=$(a8uid "$A8SEL" | tr ' ' ',')"
  # 6. only then oasgen-provider, so operation is normal for the observation window
  "${K[@]}" -n $NS scale deploy/$OGD --replicas=$A8OREP >/dev/null || ifail "INSTRUMENT FAILED: scale oasgen-provider up failed"
  if "${K[@]}" -n $NS rollout status deploy/$OGD --timeout=180s >/dev/null; then a8set "p8_oasgen_up_ok=1"; else a8set "p8_oasgen_up_ok=0"; ifail "INSTRUMENT FAILED: $OGD not Available within 180 s"; fi
  A8ARMED=; a8set "p8_oasgen_up_t=$(now)"; a8set "p8_uid_b=$(a8uid "$A8SEL" | tr ' ' ',')"   # both Deployments are back at their recorded counts
  trap 'cleanup' EXIT
  # 7. observe
  echo "== [$(ts)] arm 8: controller back, oasgen-provider back, observing rc-down 420 s"
  a8obs p8up 420
  a8set "p8_uid_c=$(a8uid "$A8SEL" | tr ' ' ',')"
  marker p8content; a8set "p8_content_t=$(now)"
  "${K[@]}" -n $NS patch $R_rd rc-down --type=merge -p '{"spec":{"content":"ZWRpdGVkIGRvd24K"}}' || echo "!!! rc-down content edit FAILED"
  echo "== [$(ts)] arm 8: content edited, observing 120 s"; a8obs p8c 120
  a8set "p8_end_t=$(now)"; a8set "p8_status=done"; marker p8end
  # informational: did the repocontent controller pod change again after oasgen-provider came back (a second rollout)?
  [ "$(/usr/bin/awk -F= '/^p8_uid_a=/{a=$2} /^p8_uid_c=/{c=$2} END{print (a!="" && a==c) ? "same" : "changed"}' "$OUT/meta.txt")" = same ] && a8set "p8_second_rollout=0" || a8set "p8_second_rollout=1"; }
arm8; A8ARMED=; trap cleanup EXIT   # a failed arm 8 restored both Deployments already; the cleanup trap is back
save arm8; echo "   arm 8 done [$(ts)]"
echo "== [$(ts)] SUMMARY"
# analyze.py prints the EXPECT lines and a final RESULT line, and exits non-zero unless every expectation passed
python3 -I "$here/analyze.py" report "$OUT" "$VER" > "$OUT/summary.txt"; arc=$?
cat "$OUT/summary.txt"
echo "[$(ts)] done; outputs in $OUT"
[ -s "$OUT/instrument-failed.txt" ] && { echo "RESULT: instrument failures recorded by run.sh (SOME FAILED, see instrument-failed.txt)"; arc=1; }
exit "$arc"

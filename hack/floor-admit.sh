#!/usr/bin/env bash
# floor-admit.sh: does the oasgen-provider version this chart DECLARES actually accept its RestDefinitions?
#
# Chart 0.17.0 to 0.21.0 declared `>= 0.76.0` but set `identifierComparison` (a RestDefinition field that
# exists from oasgen-provider 1.5.0), and nothing noticed: a strict dry run of the 32 RestDefinitions was
# 30/32 on 0.98.0 and 1.4.0 and 32/32 on 1.5.0. This script is that measurement, as a guard.
#
#   hack/floor-admit.sh --context kind-<name> [<repo root>]
#
# NOTE: this guard proves only the ADMISSION part of the floor (RestDefinition fields the CRDs accept; the strict
# dry run also refuses pageNumber.response.header.absentMeans on a CRD below 1.14.0). The
# 1.8.6 part of the floor is RUNTIME behaviour (a BranchProtection with no protection field set sends an
# all-empty body, which oasgen-provider below 1.8.6 gets 422 for) and admission cannot see it: 1.8.5 and
# 1.8.6 render byte-identical CRDs for this chart and both admit all 32. That part is guarded by
# hack/floor-runtime.sh, which runs the controller at the floor against a fake GitHub (evidence of the
# original measurement: the 2026-12-06 live run recorded in docs/log.md).
#
# 1. reads the floor: the lowest `>=` bound of krateo.io/requires-oasgen-provider in chart/Chart.yaml
#    (fails loudly if it cannot be parsed);
# 2. installs the published oasgen-provider-crds chart at the floor and requires EVERY RestDefinition that
#    `helm template` renders to pass `kubectl apply --dry-run=server --validate=strict` (prints N of N);
# 3. controls that must be REFUSED, for the right reason (otherwise the instrument is blind): a wrong-type
#    field (verbsDescription[0].method = 12345) and an unknown field (spec.resource.zzNotAField);
# 4. negative control proving the guard sees THIS bug: the same admission against oasgen-provider-crds 1.4.0
#    must refuse at least one RestDefinition, naming identifierComparison, else "floor guard blind".
#    Raise the 1.4.0 below only together with a chart that no longer sets a field 1.4.0 lacks.
#
# The CRDs are installed into the cluster for real (a write), so it refuses, before any kubectl call, unless
# --context starts with `kind-` (exit 2), passes that context on every call, and refuses a cluster that
# already has the restdefinitions CRD. It removes the CRD again on exit.
# Needs helm, kubectl, python3 with pyyaml and network access to ghcr.io. Exit: 0 pass, 1 guard failed,
# 2 instrument or usage error.
set -euo pipefail
export LC_ALL=C

NEG_VERSION="1.4.0"
CRD_CHART="oci://ghcr.io/krateo-platformops/charts/oasgen-provider-crds"
CRD_NAME="restdefinitions.ogen.krateo.io"

context="" root="."
while [ $# -gt 0 ]; do
  case "$1" in
    --context) context="${2:-}"; shift 2 ;;
    -*) echo "exit 2: unknown option $1" >&2; exit 2 ;;
    *) root="$1"; shift ;;
  esac
done
case "$context" in
  kind-?*) ;;
  *) echo "exit 2: floor-admit installs CRDs for real and needs --context kind-<name>, got '$context'; refusing" >&2; exit 2 ;;
esac
K=(kubectl --context "$context")

work="$(mktemp -d)"
cleanup() {
  "${K[@]}" delete crd "$CRD_NAME" --ignore-not-found --wait=true >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

# 1. the floor
floor="$(python3 -I - "$root/chart/Chart.yaml" <<'PY'
import re, sys, yaml
meta = yaml.safe_load(open(sys.argv[1]))
raw = str((meta.get("annotations") or {}).get("krateo.io/requires-oasgen-provider", "")).strip()
floors = []
for term in [t.strip() for t in raw.split(",") if t.strip()]:
    m = re.match(r"^(>=|!=)\s*(\d+)\.(\d+)\.(\d+)$", term)
    if not m:
        sys.exit("cannot parse term %r of krateo.io/requires-oasgen-provider %r" % (term, raw))
    if m.group(1) == ">=":
        floors.append(tuple(int(x) for x in m.groups()[1:]))
if not floors:
    sys.exit("krateo.io/requires-oasgen-provider %r has no `>=` bound" % raw)
print(".".join(str(x) for x in min(floors)))
PY
)" || { echo "exit 2: could not read the oasgen-provider floor from $root/chart/Chart.yaml" >&2; exit 2; }
[ -n "$floor" ] || { echo "exit 2: empty floor" >&2; exit 2; }
echo "floor parsed: oasgen-provider >= $floor (krateo.io/requires-oasgen-provider in chart/Chart.yaml)"

# render the chart and split the RestDefinitions, one file each, plus the two controls
mkdir "$work/chart" "$work/rd" "$work/ctl"
cp -R "$root/chart/." "$work/chart/"
sed -i.bak -e 's/CHART_VERSION/0.0.0/g' -e 's/APP_VERSION/0.0.0/g' "$work/chart/Chart.yaml"
rm -f "$work/chart/Chart.yaml.bak"
helm template github-provider-kog "$work/chart" -n krateo-system >"$work/rendered.yaml"
python3 -I - "$work/rendered.yaml" "$work/rd" "$work/ctl" <<'PY'
import copy, sys, yaml
src, rd_dir, ctl_dir = sys.argv[1:4]
rds = [d for d in yaml.safe_load_all(open(src)) if d and d.get("kind") == "RestDefinition"]
if not rds:
    sys.exit("helm template rendered no RestDefinition")
for i, d in enumerate(rds):
    yaml.safe_dump(d, open("%s/%03d-%s.yaml" % (rd_dir, i, d["metadata"]["name"]), "w"))
# controls start from a RestDefinition that does not use identifierComparison, so on an older oasgen
# the ONLY reason to refuse them is the mutation
base = next((d for d in rds if "identifierComparison" not in yaml.safe_dump(d)), None)
if base is None:
    sys.exit("every RestDefinition sets identifierComparison; no clean base for the controls")
wrong = copy.deepcopy(base)
wrong["spec"]["resource"]["verbsDescription"][0]["method"] = 12345
wrong["metadata"]["name"] = "ctl-wrong-type"
unknown = copy.deepcopy(base)
unknown["spec"]["resource"]["zzNotAField"] = True
unknown["metadata"]["name"] = "ctl-unknown-field"
yaml.safe_dump(wrong, open(ctl_dir + "/wrong-type.yaml", "w"))
yaml.safe_dump(unknown, open(ctl_dir + "/unknown-field.yaml", "w"))
PY
n="$(find "$work/rd" -name '*.yaml' | wc -l | tr -d ' ')"

"${K[@]}" apply -f - >/dev/null <<'NS'
apiVersion: v1
kind: Namespace
metadata:
  name: krateo-system
NS

# $1 = oasgen-provider-crds version; sets accepted, refused_ic (refusals naming identifierComparison)
admit() {
  local ver="$1" dir="$work/crds-$1" f out
  if "${K[@]}" get crd "$CRD_NAME" >/dev/null 2>&1; then
    echo "exit 2: $CRD_NAME already exists in $context; floor-admit needs a clean kind cluster" >&2; exit 2
  fi
  mkdir "$dir"
  helm pull "$CRD_CHART" --version "$ver" --untar --untardir "$dir" >/dev/null
  "${K[@]}" apply -f "$dir/oasgen-provider-crds/templates/" >/dev/null
  "${K[@]}" wait --for=condition=Established --timeout=60s "crd/$CRD_NAME" >/dev/null
  accepted=0 refused_ic=0
  for f in "$work"/rd/*.yaml; do
    if out="$("${K[@]}" apply --dry-run=server --validate=strict -f "$f" 2>&1)"; then
      accepted=$((accepted + 1))
    else
      case "$out" in *identifierComparison*) refused_ic=$((refused_ic + 1)) ;; esac
      echo "  [$ver] refused $(basename "$f"): $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-240)"
    fi
  done
  # both controls must be refused, and for the mutation's own reason
  local c want
  for c in wrong-type:method unknown-field:zzNotAField; do
    f="$work/ctl/${c%%:*}.yaml" want="${c##*:}"
    if out="$("${K[@]}" apply --dry-run=server --validate=strict -f "$f" 2>&1)"; then
      echo "[$ver] control ${c%%:*}: ACCEPTED, instrument blind" >&2; exit 1
    fi
    case "$out" in
      *"$want"*|*"Invalid value"*|*"must be of type"*) echo "[$ver] control ${c%%:*}: refused" ;;
      *) echo "[$ver] control ${c%%:*}: refused for another reason: $out" >&2; exit 1 ;;
    esac
  done
  "${K[@]}" delete crd "$CRD_NAME" --wait=true >/dev/null
}

# 2 and 3: the declared floor must accept every RestDefinition
admit "$floor"
echo "floor $floor: $accepted of $n RestDefinitions accepted (strict server-side dry run)"
if [ "$accepted" -ne "$n" ]; then
  echo "FAIL: the chart declares oasgen-provider >= $floor but $((n - accepted)) of its $n RestDefinitions are refused there." >&2
  echo "Raise krateo.io/requires-oasgen-provider (and the description, README and docs) or drop the field." >&2
  exit 1
fi

# 4: the same admission on $NEG_VERSION must refuse, or the guard cannot see this class of bug
admit "$NEG_VERSION"
echo "negative control $NEG_VERSION: $accepted of $n accepted, $((n - accepted)) refused ($refused_ic naming identifierComparison)"
if [ "$accepted" -ge "$n" ] || [ "$refused_ic" -lt 1 ]; then
  echo "FAIL: floor guard blind: oasgen-provider-crds $NEG_VERSION must refuse at least one RestDefinition naming identifierComparison." >&2
  exit 1
fi
echo "floor-admit: PASS"

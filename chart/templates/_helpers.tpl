{{/*
  github-provider-kog.kindEnabled — whether this release renders a kind.

  Called as (list . "<Kind>") at the top of every rd-* and configmap-* template. The answer is
  "true" or empty, so it reads directly in an `if`.

  EMPTY MEANS ALL, on purpose. `.Values.kinds` could default to the 35 names, but the CDC stores
  defaults on the composition, so an install would keep that list forever and never render a kind
  added by a later chart.

  $optIn lists the kinds that are rendered only when `kinds` names them: those that need an oasgen-provider above the chart's floor.
  OrgPropertyInfo needs 1.25.0; rendered on an older one, its RestDefinition is refused and the whole install fails.
*/}}
{{- define "github-provider-kog.kindEnabled" -}}
{{- $root := index . 0 -}}
{{- $kind := index . 1 -}}
{{- $optIn := list "OrgPropertyInfo" -}}
{{- if or (has $kind $root.Values.kinds) (and (not $root.Values.kinds) (not (has $kind $optIn))) -}}true{{- end -}}
{{- end -}}

{{/*
spec.serverURL for every RestDefinition: GitHub Enterprise's API base URL, or nothing for
github.com. oasgen (>= 0.52.0) REPLACES the document's servers[0] with it, and the endpoint host
policy is built from that, so api.github.com stops being permitted at all: a misconfigured install
fails closed instead of sending the Enterprise token to the public API.
*/}}
{{- define "github-provider-kog.serverURL" -}}
{{- with .Values.githubBaseUrl }}
serverURL: {{ . | quote }}
{{- end }}
{{- end }}

{{/*
The plural of each kind's CRD, as oasgen-provider names it (strings.ToLower(flect.Pluralize(Kind)) in plumbing's crdgen). A TABLE, not a
rule: three of them surprise (actionsvariablerepoes, orginfoes, teamrepoes) and two stay as they are (repotopics, automatedsecurityfixes). Read from
34 of the CRDs of a cluster on oasgen-provider 1.21.0; orginfoes and orgpropertyinfoes follow from flect's rule for a word ending in o. hack/assert-one-copy.py checks that it lists exactly the kinds of the rd-*
templates and, in CI, that it equals the plurals oasgen-render generates. A new kind needs a line here.
*/}}
{{- define "github-provider-kog.plurals" -}}
ActionsVariableOrg: actionsvariableorgs
ActionsVariableRepo: actionsvariablerepoes
Autolink: autolinks
AutomatedSecurityFixes: automatedsecurityfixes
BranchProtection: branchprotections
CodeSecurityConfig: codesecurityconfigs
Collaborator: collaborators
CustomProperty: customproperties
DeployKey: deploykeys
DeploymentBranchPolicy: deploymentbranchpolicies
Environment: environments
EnvironmentVariable: environmentvariables
GitRef: gitrefs
Issue: issues
Label: labels
Milestone: milestones
OrgInfo: orginfoes
OrgMembership: orgmemberships
OrgPropertyInfo: orgpropertyinfoes
OrgRuleset: orgrulesets
OrgWebhook: orgwebhooks
PullRequest: pullrequests
Release: releases
RepoContent: repocontents
RepoCustomPropertyValue: repocustompropertyvalues
RepoDeployment: repodeployments
RepoRuleset: reporulesets
RepoTopics: repotopics
RepoWebhook: repowebhooks
Repository: repositories
RunnerGroup: runnergroups
Team: teams
TeamMembership: teammemberships
TeamRepo: teamrepoes
UserRepository: userrepositories
Workflow: workflows
{{- end -}}

{{/*
github-provider-kog.foreignOwners: the owners, other than this release, of the CRDs of the enabled kinds.

Called as (dict "root" . "crds" <CRD name -> the object found, or empty>). oasgen-provider writes the owner of a CRD as
<namespace>/<RestDefinition name> in the annotation krateo.io/owned-by-restdefinition, and a RestDefinition of this chart is
called <release>-<lower-case kind> in the release's namespace. Returns the foreign owners separated by spaces, or empty.
*/}}
{{- define "github-provider-kog.foreignOwners" -}}
{{- $root := .root -}}
{{- $crds := .crds -}}
{{- $owners := list -}}
{{- range $kind, $plural := include "github-provider-kog.plurals" $root | fromYaml -}}
{{- if include "github-provider-kog.kindEnabled" (list $root $kind) -}}
{{- $crd := index $crds (printf "%s.%s" $plural $root.Values.resourceGroup) | default dict -}}
{{- $owner := dig "metadata" "annotations" "krateo.io/owned-by-restdefinition" "" $crd -}}
{{- $me := printf "%s/%s-%s" $root.Release.Namespace $root.Release.Name (lower $kind) -}}
{{- if and $owner (ne $owner $me) -}}{{- $owners = append $owners $owner -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- join " " $owners -}}
{{- end -}}

{{/*
github-provider-kog.ownerExists: "true" when one of the owners is still there.

Called as (dict "owners" <result of foreignOwners> "restDefinitions" <the RestDefinitions found>). An owner that has gone does not block.
*/}}
{{- define "github-provider-kog.ownerExists" -}}
{{- $owners := splitList " " .owners -}}
{{- $exists := "" -}}
{{- range .restDefinitions -}}
{{- if has (printf "%s/%s" .metadata.namespace .metadata.name) $owners -}}{{- $exists = "true" -}}{{- end -}}
{{- end -}}
{{- $exists -}}
{{- end -}}

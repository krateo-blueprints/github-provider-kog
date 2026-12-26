---
type: Component
title: github-provider-kog — index
description: The map of the github-provider-kog doc bundle — a Krateo KOG provider that exposes 35 GitHub resources (repository, access, repository configuration, CI/CD, work tracking, governance) as github.krateo.io Kubernetes kinds via oasgen-provider.
resource: oci://ghcr.io/krateo-blueprints/charts/github-provider-kog
tags: [krateo, kog, oasgen-provider, github, blueprint-authoring]
timestamp: 2026-09-09T00:00:00Z
---

# github-provider-kog

github-provider-kog is a Krateo **KOG** (Krateo OpenAPI Generation) provider,
built on [`oasgen-provider`](https://github.com/krateo-platformops/oasgen-provider),
that exposes **35 GitHub REST resources** as Kubernetes kinds under the
`github.krateo.io` group.

It started as the in-cluster git transport for **Krateo portal blueprint authoring** —
`Repository` → `GitRef` → `RepoContent` per file → `PullRequest`, entirely as
`github.krateo.io` apiserver CRs. That route has been superseded: the frontend now
publishes through a `BuilderPublish` claim over `git-provider`
(`AUTOPILOT_PUBLISH_VIA_GIT_PROVIDER` defaults to `"true"`), so the companion proxy plugin
those git-write kinds needed was removed and the publish chain left `github.krateo.io`.
All three of the kinds have since returned natively, without the plugin — `RepoContent`,
`PullRequest` and `GitRef`. What each did, and what a native restoration
takes, is recorded in [design-repocontent](./design-repocontent.md),
[design-pullrequest](./design-pullrequest.md) and [design-gitref](./design-gitref.md).

What the chart covers is the GitHub surface a platform team otherwise configures by hand
— who has access, how a repository is set up, what CI/CD may do, and the org-level policy
over both — as CRs a composition can declare, with `Repository` creating the destination
itself.

## The kinds

| Group | Kinds |
|-------|-------|
| **Repository** | `Repository`, `UserRepository`, `GitRef` |
| **Access** | `Team`, `TeamRepo`, `TeamMembership`, `Collaborator`, `OrgMembership` |
| **Repository configuration** | `RepoWebhook`, `OrgWebhook`, `DeployKey`, `Environment`, `RepoRuleset`, `OrgRuleset`, `Autolink`, `BranchProtection` |
| **CI/CD** | `ActionsVariableRepo`, `ActionsVariableOrg`, `EnvironmentVariable`, `RunnerGroup`, `DeploymentBranchPolicy`, `Workflow` |
| **Work tracking** | `Label`, `Milestone`, `Issue`, `PullRequest`, `Release`, `RepoDeployment`, `RepoContent` |
| **Governance** | `CustomProperty`, `RepoCustomPropertyValue`, `RepoTopics`, `CodeSecurityConfig`, `AutomatedSecurityFixes` |
| **Lookups** (read only) | `OrgInfo`; `OrgPropertyInfo` (opt-in, not among the 35) |

Four facts hold across the whole set:

- **All 35 are installed by default.** Each RestDefinition runs one controller pod whether
  or not a CR of its kind exists, so `kinds` lets an install choose which ones render
  ([configuration](./configuration.md)).
- **Every one of the 35 is native**, calling `api.github.com` directly. The chart renders
  35 ConfigMaps + 35 RestDefinitions and ships **no runtime component** — no Deployment,
  no Service, no image, no proxy ([overview](./overview.md)).
- **One PAT can drive the whole chart.** Every kind gets its own `<Kind>Configuration`
  auth kind, but they may all share one name — `chart/samples/configurations.yaml`
  ships 34 of 35 under `github-blueprints-config` (`UserRepository` creates repos in the
  token's own account, so it gets its own). The rights that token needs do differ by kind
  ([usage](./usage.md)).
- **Case-insensitive adoption (`Collaborator` login, `UserRepository` name) needs oasgen-provider ≥ 1.5.0.** Below it a strict client refuses the two RestDefinitions, and a non-strict install drops the field so the match stays exact ([configuration](./configuration.md)).
- **oasgen-provider ≥ 1.14.0 is required.** 1.14.0 is where a `pageNumber` findby must name its own end signal: `Collaborator`, `PullRequest` and `UserRepository` declare `response.header` with `absentMeans: lastPage`, a field the `RestDefinition` CRD does not have below 1.14.0 (it is dropped silently, and every lookup of 100 items or fewer then reads Indeterminate; see [upgrading](./upgrading.md#upgrading-to-the-next-release-oasgen-provider-1140-first-or-in-the-same-edit)). 1.8.6 is where a `BranchProtection` with no protection field set stops being refused by GitHub with a 422 (a runtime behaviour measured 2026-12-06: below 1.8.6 the create body lacks the explicit nulls GitHub requires, so the CR retries forever; a CR that sets at least one protection field is unaffected, see [upgrading](./upgrading.md#upgrading-to-the-release-after-0211-oasgen-provider--186-first)); 1.8.6 and every older floor are implied by 1.14.0. 1.5.0 is where `RestDefinition` gains `identifierComparison`, which `Collaborator` and `UserRepository` set since chart 0.17.0 ([#152](https://github.com/krateo-blueprints/github-provider-kog/pull/152)); below it a strict client refuses those two RestDefinitions and a non-strict install drops the field ([known issue](./upgrading.md#known-issue-chart-0170-to-0210-declare-an-oasgen-provider-floor-that-is-too-low)). The floor was 0.76.0 before that: 0.76.0 is where a create whose outcome is unknown stops at `CreateOutcomeUnknown` instead of being sent again ([#746](https://github.com/krateo-platformops/oasgen-provider/issues/746)); below it, `Issue`, `RepoDeployment` and a draft `Release` can leave duplicates on GitHub ([usage](./usage.md#work-tracking--issues-releases-deployments)). 0.77.0 was excluded separately, and the floor now implies it: on it a `PullRequest`, `Collaborator` or `UserRepository` whose create outcome is unknown shows `Creating` forever instead of `CreateOutcomeUnknown`, so nothing prompts anyone to act ([#758](https://github.com/krateo-platformops/oasgen-provider/issues/758), fixed in 0.78.0; [usage](./usage.md#a-cr-stuck-after-an-unknown-create)). An earlier floor, 0.61.0, is where oasgen-provider refuses to uninstall a generated CRD whose instances it cannot count when a RestDefinition is removed ([#576](https://github.com/krateo-platformops/oasgen-provider/issues/576)); below it, narrowing `kinds` or uninstalling the chart can cascade-delete live CRs ([usage](./usage.md#keeping-a-repository-when-its-cr-is-deleted)).
  Earlier floors are subsumed: 0.52.0 adds `RestDefinition.spec.serverURL`, which `githubBaseUrl` sets for GitHub Enterprise; 0.38.0 is where the `GitRef` pattern
  admission guard reaches the generated CRD; `GitRef`'s create resolves its base sha with
  a dependent-lookup chain that landed in 0.36.0; the
  `compareScope: updatable` that 27 of 35 declare needs ≥ 0.23.0, now subsumed.

Two GitHub surfaces are deliberately absent: Actions/Dependabot/Codespaces **secrets**,
which need a client-side LibSodium sealed box no RestDefinition can compute, and
`VulnerabilityAlerts`, whose GET never returns a body to derive a status from. Both are
explained in [overview](./overview.md) — note that **variables are not secrets** and are
covered.

## The bundle (start here)

- [overview](./overview.md) — what the 35 kinds cover, how oasgen-provider turns the
  chart into live CRDs and controllers, how each kind decides drift (`compareScope`),
  what keeps all 35 native, what the git-write kinds were and which have returned, and
  where the coverage stops.
- [usage](./usage.md) — install as a Krateo component, provision the token and
  Configuration CRs, drive the kinds, and verify.
- [configuration](./configuration.md) — the whole surface: the one chart value, the
  RestDefinition mappings, and the invariants that must hold.
- [upgrading](./upgrading.md) — upgrades that cross an oasgen-immutable field: the
  pre-roll immutable-field gate (oasgen-provider #290) and the `PullRequest`
  `identifiers` `[number]`→`[head, base]` migration — pause the composition-rendered
  CRs, delete+recreate the CRD, re-adopt via `findby`.
- [api](./api.md) — the generated CRDs (the 35 resource kinds + their
  `<Kind>Configuration`) and the CompositionDefinition the CDC derives from
  `values.schema.json`.
- [design-repocontent](./design-repocontent.md),
  [design-pullrequest](./design-pullrequest.md), [design-gitref](./design-gitref.md) —
  one per git-write kind that left with the plugin: what the proxy plugin did for it, and
  the native RestDefinition that replaces it — `RepoContent`, `PullRequest` and `GitRef`
  all restored.
- [examples](./examples.md) — the runnable examples under `examples/`.
- [release](./release.md) — how a release ships (one tag → both charts on GHCR and in the helm index).
- [log](./log.md) — curated history.
- [llms.txt](./llms.txt) — the file-by-file index of this bundle.

## Layout

- `chart/` — the only first-class chart, and now the whole of what is shipped. It ships 35
  `RestDefinition`s (`ogen.krateo.io/v1alpha1`), the trimmed OpenAPI 3.0 spec each
  references (as a `ConfigMap`, copied in verbatim by `.Files.Get` — no kind needs a
  `tpl` pass), and `values.schema.json`. No `Deployment`, no `Service`, no image.
- `chart/assets/` — the 35 trimmed OpenAPI specs, one per kind
  (`repository.yaml`, `team.yaml`, `branchprotection.yaml`, and 29 more).
- `chart/samples/` — the full `<Kind>Configuration` set (`configurations.yaml`, all 35)
  and one test CR per kind.
- `docs/design-*.md` — one restoration design per git-write kind that left with the
  plugin, so what the deleted plugin did survives the deletion.

There is no `CompositionDefinition` file checked in: when the chart is installed as a
Krateo component, the core-provider CDC generates its CompositionDefinition CRD from
`values.schema.json` ([api](./api.md)).

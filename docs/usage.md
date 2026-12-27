---
type: Usage
title: github-provider-kog — usage
description: How to run the provider — install it as a Krateo component, provision the GitHub token Secret and one Configuration CR per kind (all 35 may share a single name), create the destination repository with Repository, drive the other 34 kinds group by group (access, repository configuration, CI/CD, work tracking, governance), and verify the generated CRDs and controllers. The chart ships no runtime component of its own.
resource: oci://ghcr.io/krateo-blueprints/charts/github-provider-kog
tags: [krateo, install, oasgen-provider, github]
timestamp: 2026-09-09T00:00:00Z
---

# Usage

## Prerequisite

A Krateo cluster with `oasgen-provider` **≥ 1.14.0**, running (it provides
`restdefinitions.ogen.krateo.io` and generates the CRDs + a controller per kind).

0.9.x carried the four kinds the chart started with, but the floor is now **1.14.0**.
1.14.0 is where a `pageNumber` findby must name its own end signal: `Collaborator`, `PullRequest` and `UserRepository` declare `response.header` with `absentMeans: lastPage`, a field the `RestDefinition` CRD does not have below 1.14.0 (it is dropped silently, and every lookup of 100 items or fewer then reads Indeterminate; see [upgrading](./upgrading.md#upgrading-to-the-next-release-oasgen-provider-1140-first-or-in-the-same-edit)). 1.8.6 is where a `BranchProtection` with no protection field set stops being refused by GitHub with a 422 (a runtime behaviour measured 2026-12-06: below 1.8.6 the create body lacks the explicit nulls GitHub requires, so the CR retries forever; a CR that sets at least one protection field is unaffected, see [upgrading](./upgrading.md#upgrading-to-the-release-after-0211-oasgen-provider--186-first)); 1.8.6 and every older floor are implied by 1.14.0. 1.5.0 is where `RestDefinition` gains `identifierComparison`, which `Collaborator` and `UserRepository` set since chart 0.17.0 ([#152](https://github.com/krateo-blueprints/github-provider-kog/pull/152)); below it a strict client refuses those two RestDefinitions and a non-strict install drops the field ([known issue](./upgrading.md#known-issue-chart-0170-to-0210-declare-an-oasgen-provider-floor-that-is-too-low)). The floor was 0.76.0 before that: 0.76.0 is where a create whose outcome is unknown stops at `CreateOutcomeUnknown` instead of being sent again ([#746](https://github.com/krateo-platformops/oasgen-provider/issues/746)); below it, `Issue`, `RepoDeployment` and a draft `Release` can leave duplicates on GitHub ([below](#work-tracking--issues-releases-deployments)). 0.77.0 was excluded separately, and the floor now implies it: on it a `PullRequest`, `Collaborator` or `UserRepository` whose create outcome is unknown shows `Creating` forever instead of `CreateOutcomeUnknown`, so nothing prompts anyone to act ([#758](https://github.com/krateo-platformops/oasgen-provider/issues/758), fixed in 0.78.0; [below](#a-cr-stuck-after-an-unknown-create)). The chart declares this as `krateo.io/requires-oasgen-provider: ">= 1.14.0"` in `Chart.yaml`. The annotation exists since 0.15.0; chart 0.17.0 to 0.21.0 declare `>= 0.76.0, != 0.77.0`, which understates the need. The Krateo installer's floor gate reads it and refuses to pin this chart beside an oasgen-provider that violates it. A plain `helm install` checks nothing. oasgen-provider has also retracted 0.77.0 itself ([retracted-versions.yaml](https://github.com/krateo-platformops/oasgen-provider/blob/main/retracted-versions.yaml), [#784](https://github.com/krateo-platformops/oasgen-provider/pull/784)), so the installer refuses a 0.77.0 pin whichever chart sits beside it. An earlier floor, 0.61.0, is where oasgen-provider refuses to uninstall a generated CRD whose instances it cannot count when a RestDefinition is removed ([#576](https://github.com/krateo-platformops/oasgen-provider/issues/576)); below it, narrowing `kinds` or uninstalling the chart can cascade-delete live CRs ([below](#keeping-a-repository-when-its-cr-is-deleted)).
Before that the floor was 0.52.0, which adds `RestDefinition.spec.serverURL`, which `githubBaseUrl` sets for GitHub Enterprise
(below it the field would be dropped silently and requests would reach api.github.com). Before
that the floor was 0.38.0, where the `GitRef` pattern admission guard reaches the generated CRD. `GitRef`'s
create resolves its base sha with `dependentLookups`, a primitive that landed in 0.36.0.
27 of 35 kinds also set `compareScope: updatable`, a value
`RestDefinition` CRDs below 0.23.0 reject on apply so their kinds never appear — the
earlier floor, now subsumed by 1.14.0.

Nothing else is required. The chart renders 35 ConfigMaps and 35 RestDefinitions and
nothing more: there is no Deployment, no Service and no image of its own to pull. Every
verb of every kind is a native call to `api.github.com`, made by the
rest-dynamic-controller oasgen-provider generates.

## Install — as a Krateo component

Per the Krateo "everything is a Composition" rule, this chart is installed as a
**component** — a `component-pins` entry that becomes a `CompositionDefinition`
reconciled by the core-provider CDC — not via `helm install`. The core-provider
generates this chart's CompositionDefinition CRD from `values.schema.json`
([api](./api.md)); pin the chart in the Installer and the CDC does the rest:

```yaml
# Installer CR — component-pins entry (illustrative)
- chart: github-provider-kog
  version: <released version>
  repository: oci://ghcr.io/krateo-blueprints/charts
```

For local development against a kind cluster only:

```console
$ helm upgrade --install github-provider-kog ./chart --namespace krateo-system
```

### One installation per kind and cluster

From the release after 0.27.2 the chart refuses to render when another live installation in the cluster already owns one of the
kinds it is asked to install. Nothing of the second copy is created. The reason is that a CustomResourceDefinition has one owner:
oasgen-provider refuses a second RestDefinition for the same kind, but the refused RestDefinitions stay behind, and the controller
of a kind takes the first RestDefinition of that kind by namespace and name
([oasgen-provider#1380](https://github.com/krateo-platformops/oasgen-provider/issues/1380)). Measured with 0.27.2 (oasgen-provider
1.21.0, core-provider 2.13.193, through Krateo): deleting a second, refused copy damaged the first.

What the refusal says is fixed text, with no names in it: *github-provider-kog is already installed in this cluster for one or more
of these kinds. One installation per kind and cluster: use the existing one and delete this one, or choose other `kinds`.* The
owner of a kind is written by oasgen-provider in the annotation `krateo.io/owned-by-restdefinition` of the kind's
CustomResourceDefinition, as `<namespace>/<release>-<kind>`; your platform team reads it there.

| Situation | Result |
|---|---|
| first installation, repeated render, upgrade, narrowing or widening `kinds`, install again after a complete removal | allowed: the owner is this release |
| another installation of one of the kinds you ask for | **refused** |
| another installation with no kind in common (for example one with `kinds: [Issue]` beside one with `kinds: [Repository]`) | allowed: the conflict is per kind. Not measured yet. |
| another `resourceGroup` | allowed: a different CRD |
| the owner of a kind no longer exists (its RestDefinition is gone) | allowed |
| `helm template` | not checked: it sees no cluster |

The check reads the CustomResourceDefinition of each kind you ask for and, only if one names another owner, lists the
RestDefinitions of the whole cluster. Whoever installs needs `get` on CustomResourceDefinitions and `list` on RestDefinitions across the
cluster. Under Krateo this needs nothing from you: chart-inspector renders the chart with read access to every resource and derives the
rights of the composition controller from what the render read. The same lookups were measured with
azuredevops-provider-kog 0.34.0 (no "forbidden" in the logs); here they are measured in the upgrade test of this release. With a plain
`helm install` or `helm upgrade` by an account that may not read them, Helm stops the render with the API's "forbidden" (Helm
returns the error of a `lookup`, it does not read it as empty; helm `pkg/engine/lookup_func.go`). Set `checkExistingInstallation: false`
then, **on install and on every upgrade**; oasgen-provider still refuses a second owner of a kind, but the refused copy stays
behind, which is what the check prevents. A release upgraded with `--reuse-values` has no such value and keeps the check.

The config chart `github-provider-kog-config` has no such check and needs none: a second copy in another namespace only creates
`<Kind>Configuration` objects there, and the kinds' CRDs are the same ones.

### Removing an existing refused second copy

This is for a second copy of 0.27.2 or older that oasgen-provider refused. Deleting it alone damages the first copy: its
RestDefinitions stay in deletion ([oasgen-provider#1383](https://github.com/krateo-platformops/oasgen-provider/issues/1383)), and
the controllers of the first copy may follow them
([oasgen-provider#1380](https://github.com/krateo-platformops/oasgen-provider/issues/1380)). The resources of the first copy are then
no longer maintained and can't be deleted.

**Update oasgen-provider to 1.24.0 or later first.** Refused RestDefinitions that are stuck in deletion then go by themselves, with
nothing cleared by hand. Measured with this chart and 2 kinds, one run each:

| Before the update | Second copy in | After the update to 1.24.0 |
|---|---|---|
| 1.22.0 or 1.23.0 | another namespace | the first copy works again without further steps |
| 1.23.0 | the same namespace | the stuck copy went after 6 s, but the first copy did **not** recover: see [Repairing the first copy](#repairing-the-first-copy) |

**Don't rely on `Ready`.** In the last case a `Repository` said `Ready=True` for about 82 minutes while no controller was running: the
status keeps its last value when nobody is left to change it. Check the controllers and their access rights instead.

#### If you can't update yet

These steps were measured on oasgen-provider 1.21.0 and 1.22.0, **not on 1.23.0**. `SECOND` is the namespace of the **refused** copy.

1. Delete its composition of github-provider-kog-config, then its composition of github-provider-kog. Don't wait for the second.
2. List its RestDefinitions, and for each one the owner of its kind:

   ```sh
   SECOND=<namespace of the refused copy>
   kubectl get restdefinitions.ogen.krateo.io -n "$SECOND"
   kubectl get crd -o custom-columns='CRD:.metadata.name,OWNER:.metadata.annotations.krateo\.io/owned-by-restdefinition' \
     | grep -E '^CRD|github.krateo.io'
   ```

3. Only for a RestDefinition that is **not** named in the `OWNER` column, release it:

   ```sh
   kubectl patch restdefinitions.ogen.krateo.io <name> -n "$SECOND" --type=merge -p '{"metadata":{"finalizers":[]}}'
   ```

   Never do this to a RestDefinition that is named there: it belongs to the working copy, and its finalizer protects your resources.
   The finalizer that holds a refused one is `managedresource.krateo.io/finalizer`.

The same steps repair a first copy that is already damaged, as long as its access rights still exist. Measured with chart 0.27.2 and
oasgen-provider 1.21.0: released right after the deletion, the first copy was never disturbed; released 8 minutes later, its resources
were Ready again after 2 minutes. They don't bring back access rights that are gone, which can happen on 1.23.0.

Until you do this, a refused copy with the same values does no harm. If the two copies have **different values**, for example another
`githubBaseUrl`, don't leave it in place.

Updating the first installation to the release with the check works while that stuck copy is there: the first installation is the
owner of the CRDs, so the check lets it pass.

#### Repairing the first copy

Only if a kind's controller is still not available after the update to 1.24.0. `FIRST` is the namespace of the **working** copy.

1. Find the controllers that aren't available. Their names end in `-<kind>-controller`:

   ```sh
   FIRST=<namespace of the first copy>
   kubectl get deployments -n "$FIRST"
   ```

2. Delete the Deployment of one such controller, and only that. oasgen-provider creates it again together with its access rights:

   ```sh
   kubectl delete deployment <release>-<kind>-controller -n "$FIRST"
   ```

3. Wait until it is available again, then do the same for the next kind.

Measured once, on 1.24.0, after 1.23.0 had removed the access rights of both kinds: the first kind was complete after 25 s and the second
after 65 s, a change made on GitHub's side was corrected again, no object was created or deleted there, and the RestDefinitions and CRDs
stayed the same objects. Waiting 30 minutes after the update, and restarting oasgen-provider and waiting another 30, had not helped.

## Provision the token and the Configuration CRs

Each RestDefinition's OpenAPI declares a bearer `securityScheme`, so oasgen-provider
generates a per-kind `<Kind>Configuration` CRD and adds `spec.configurationRef` to
every resource CR. Provision, **out-of-band**, a token Secret plus one Configuration
CR per kind pointing at it. First the Secret:

```console
$ kubectl create secret generic gh-token \
    --namespace krateo-system \
    --from-literal=token=<YOUR_GITHUB_PAT>   # PAT scopes: repo (one repository's settings)
                                             # + repo creation in the org (Repository)
                                             # + admin:org for the org-scoped kinds
```

`Repository` needs **more** than the repository-scoped kinds: creating a repository in an
organization is an admin operation, not a write against a repository that already exists.
A classic token needs `repo`; a fine-grained token needs the organization permission
**Administration: read & write** on top of the repository permissions the rest use. A
token scoped for one repository's settings drives those kinds and fails on `Repository`
alone.

The 35 kinds spread the same way: a single PAT can drive the whole chart, but the rights
it needs grow with the groups you actually use.

| kinds | what the token must be allowed to do | classic scope |
|---|---|---|
| `Issue`, `PullRequest`, `Label`, `Milestone`, `Release`, `RepoDeployment`, `RepoContent` | write issues, labels, releases, deployments and file contents on one repository | `repo` |
| `RepoWebhook`, `DeployKey`, `Environment`, `DeploymentBranchPolicy`, `RepoRuleset`, `BranchProtection`, `Autolink`, `Collaborator`, `AutomatedSecurityFixes`, `ActionsVariableRepo`, `EnvironmentVariable`, `Workflow` | administer one repository's settings | `repo` |
| `Repository` | create and delete repositories in the organization | `repo`, and the org must permit the token to create repositories |
| `UserRepository` | create and configure repositories under the token's own user account | `repo` |
| `Team`, `TeamMembership`, `TeamRepo`, `OrgMembership`, `OrgWebhook`, `OrgRuleset`, `ActionsVariableOrg`, `RunnerGroup`, `CustomProperty`, `CodeSecurityConfig` | administer the organization | `admin:org`, on top of `repo` |

Fine-grained tokens do not map onto that column: they grant one permission per area —
repository **Administration**, **Webhooks**, **Environments**, **Variables**, and
organization **Members**, **Administration**, **Custom properties**, **Self-hosted
runners** — and GitHub's reference page for the endpoint a kind calls is the authority
on which one. The endpoint per kind is in [configuration](./configuration.md). Expect a
token that drives the repository-scoped kinds perfectly to `403` on the org-scoped ones
until it is widened.

`PullRequest` needs two repository permissions on a fine-grained token: **Pull requests:
read & write** and **Contents: read**. Without Contents, reading pull requests still
works, so a CR whose pull request already exists observes normally. Only the create fails:
GitHub refuses it with `422` "not all refs are readable", because it must read the head and
base branches. A refusal is permanent, but the controller keeps retrying it on every resync
([krateo-platformops/oasgen-provider#768](https://github.com/krateo-platformops/oasgen-provider/issues/768)),
so a token missing Contents shows up as a steady stream of `422` responses rather than one
failure. Fine-grained permissions can be edited in place, so adding Contents: read fixes
it without changing the Secret. This was seen on 2026-11-17 by another Krateo provider
session (keycloak-provider-kog), running this chart's `PullRequest` kind with a token
scoped to a single repository.

Then one Configuration per kind. They may all share a name — the kind is implied by the
resource that references it — which is why `chart/samples/configurations.yaml` ships 34
of the 35 under the same `github-blueprints-config` — all but `UserRepository`, whose
repositories are created in the token's own account, so it gets its own Configuration
carrying the intended user's token:

```yaml
apiVersion: github.krateo.io/v1alpha1
kind: RepositoryConfiguration    # one of 35: TeamConfiguration, RepoRulesetConfiguration,
                                 # LabelConfiguration, EnvironmentConfiguration,
                                 # CustomPropertyConfiguration, …
metadata:
  name: github-blueprints-config
  namespace: krateo-system
spec:
  authentication:
    bearer:
      tokenRef:
        name: gh-token
        namespace: krateo-system
        key: token
```

Two things about that set:

- **You only need the Configurations for the kinds you use.** The rest are inert — a
  `<Kind>Configuration` with no resource CR referencing it costs nothing. Applying the
  whole file is simply the least fiddly way to start.
- **`CodeSecurityConfig`'s is `CodeSecurityConfigConfiguration`.** The kind is named
  `CodeSecurityConfig`, not `CodeSecurityConfiguration`, precisely so the generated auth
  kind reads that way instead of a doubled `…ConfigurationConfiguration`.

Whatever drives these kinds **references** these Configuration CRs
(`spec.configurationRef.name`); nothing in the portal creates them or the Secret. The PAT
is created and stored by an operator, never handled by the browser or snowplow.

## Create the destination repository

`Repository` creates the repo every other repository-scoped kind then configures, so it
comes **first**. Like all 35 kinds it is fully native: create (`POST /orgs/{org}/repos`)
and get/update (`GET`/`PATCH /repos/{org}/{name}`) go straight to
`api.github.com`. See `chart/samples/test-repository.yaml`:

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: Repository
metadata:
  name: test-demo-destination
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  org: krateo-blueprints
  name: demo-destination
  description: "Destination repository created by Krateo"
  private: true
  auto_init: true
```

Five things to know before you apply it:

- **Leave `auto_init: true`** (it is the OAS default). A repository created with
  `auto_init: false` has no commit and therefore no default branch, so everything that
  addresses a branch — `BranchProtection`, a `~DEFAULT_BRANCH` ruleset condition, a
  `Release` creating its tag from `main` — has nothing to bind to until someone commits
  by hand.
- **The path params are `org` and `name`, not GitHub's `owner`/`repo`.** Deliberate:
  the same two CR fields serve the create path (`/orgs/{org}/repos`), the create body
  (`name`) and the get/update/delete path (`/repos/{org}/{name}`), so the CRD carries
  one pair of fields instead of an `org`/`owner` duplicate to keep in sync. The
  repository-scoped kinds that configure it keep GitHub's own `owner`/`repo` spelling —
  that pair is this `org`/`name` pair, named the way GitHub names it.
- **Editing an applied `Repository` reaches GitHub, but only for fields `PATCH` can
  send.** The RestDefinition sets `compareScope: updatable` rather than the default
  `fullSpec`, so Observe compares exactly the spec fields the update body can express:
  `description`, `homepage`, `has_issues`, `has_wiki` and `has_projects` are compared and
  pushed. `default_branch` and `archived` are update-body-only, so they are not spec fields
  and cannot be set from the CR at all. `auto_init`, `gitignore_template` and
  `license_template` are not reconciled under *any* scope, because GitHub never echoes
  them on `GET` and the comparison skips a spec key the response does not carry. Set them
  at create time; changing them afterwards does nothing.
- **`private` and `visibility` are honoured at create and ignored thereafter, on
  purpose.** They are kept out of the `PATCH` body, so flipping a repository's exposure in
  GitHub is *not* reverted by the next reconcile, and editing them on the applied CR does
  nothing. Change exposure in GitHub. This is deliberate rather than an omission: consumers
  render a `Repository` on every composition and core-provider's default `UpgradePolicy` is
  `Automatic`, so while these were compared, a consumer changing its rendered value did not
  only affect repositories created afterwards — it PATCHed the ones that already existed,
  and a private→public flip is not undone by flipping back (forks, clones, caches and
  search indexing survive it). That makes `updatable` **load-bearing** on this kind rather
  than defensive: GitHub echoes both fields on every `GET`, so `fullSpec` — which is also
  what you get by deleting the line — would compare them straight back in
  ([configuration](./configuration.md)).
- **Org-scoped and user-scoped creates are separate kinds.** This `Repository` kind maps
  the org-scoped create (`POST /orgs/{org}/repos`); GitHub's other create endpoint,
  `POST /user/repos` for user-owned repos, is its own kind, `UserRepository` — a
  RestDefinition has one create verb and cannot choose between two paths at runtime. Krateo
  destinations are normally org-owned; use `UserRepository` when the destination belongs to
  the token's own account.

**Deleting a `Repository` CR deletes the repository on GitHub**, code and history included
(GitHub's `DELETE /repos/{owner}/{repo}`); so does deleting a `UserRepository` CR. See
[Keeping a repository when its CR is deleted](#keeping-a-repository-when-its-cr-is-deleted).
The full spec/status field list is in [api](./api.md).

### `custom_properties` is create-only

`spec.custom_properties` (an open object of property name to value) is sent in the create body (`POST /orgs/{org}/repos`)
and is not part of the update body (`PATCH /repos/{org}/{name}`). It takes effect only when the repository is created.
Measured on oasgen-provider 1.11.0 (kind, fake GitHub, 2026-12-07), editing it on an existing `Repository` shows:

- Within about 1 s the controller sends one `PATCH` carrying only the updatable fields at their current values
  (`default_branch`, `description`), with no `custom_properties`. Every spec edit sends this one `PATCH`.
- Then `Ready=False`, reason `SpecChangeOutsideCompareScope`, message `spec.custom_properties changed at generation 3;
  spec.custom_properties is outside this kind's compareScope, so the change is never compared; revert it or widen
  compareScope`. It held for 420 s with no change, `Synced` stayed `True`, and GitHub still held the original value.
- `UpdateBodyComplete` stays `True` ("0 of 2 request-body paths were pruned from the last update"). It does not mention
  `custom_properties`, because that field is not an update-body path.
- Reverting the edit sends one more `PATCH` of the same two fields and `Ready` returned to `True` after 17 s.

To set or change custom property values on an existing repository, use the `RepoCustomPropertyValue` kind (one CR per
property per repository, see [RepoCustomPropertyValue](#repocustompropertyvalue--one-property-of-one-repository)); leave
`spec.custom_properties` for the values a repository should have from its creation. See
[Held Ready reasons](#held-ready-reasons-classified-terminal).

### Keeping a repository when its CR is deleted

Annotate the CR:

```yaml
metadata:
  annotations:
    krateo.io/deletion-policy: orphan
```

rest-dynamic-controller then releases the CR's finalizer without calling GitHub, and the
repository stays. It reads the annotation through unstructured-runtime (`pkg/meta`):
`krateo.io/deletion-policy: orphan` keeps the external object, and so does
`krateo.io/management-policy: observe-create-update` or `observe`. **Before oasgen-provider
0.85.2** one combination defeats it: `krateo.io/management-policy: observe-delete` deletes the
external object **whatever the deletion policy says**. From 0.85.2 (unstructured-runtime
v1.30.0) `orphan` wins over every management policy: the controller releases the finalizer
without calling GitHub. Measured live on 2026-11-25 with a `Repository` carrying both
annotations: on 0.84.0 the controller sent `DELETE` and the repository was deleted; on 0.94.0 it
sent nothing and the repository stayed. This chart supports oasgen-provider from 1.14.0, so on a
cluster that may run an older version, still never set `observe-delete` on a CR you protect with
`orphan`.
The annotation must be on the CR **before** it is deleted. The portal's builder-publish chart sets it on the `Repository` it
renders, so uninstalling a publish never removes the published repository.

A `UserRepository` can **adopt** a repository that already exists in the token's account (its
findby matches by name, ignoring case from oasgen-provider 1.5.0: a spec `Kog-Probe` adopts `kog-probe`, and `status.name` then holds GitHub's spelling, which every later get, update and delete uses because of the explicit `requestFieldMapping` on `name`). Deleting that CR deletes the adopted repository too, although Krateo
never created it, so annotate it if you adopt an existing repository.

A `Collaborator` login is matched ignoring case too (oasgen-provider 1.5.0 and later): `login: OcToCaT` adopts the direct collaborator `octocat` with no PUT. The CR keeps its own spelling in the path of later PUT and DELETE calls (there is no `requestFieldMapping` for `{login}`), and GitHub accepts a mixed-case login there. On oasgen-provider below 1.5.0 the match is exact, so a CR whose case differs from GitHub's issues a PUT on every reconcile and never becomes Ready. A `PullRequest` is still matched exactly, because branch names are case-sensitive.

Removing the `Repository` RestDefinition (narrowing `kinds`) or uninstalling the chart normally
does not cascade to the CRs, because oasgen-provider refuses to drop a CRD that still has
instances. **Before oasgen-provider 0.61.0 that refusal has a hole**: if the kind cannot be listed
at that moment (its CRD version not served, for example), the instance count reads as zero and
the CRD is uninstalled with its CRs, which are then marked for deletion. Measured on oasgen
0.60.0 (oasgen-provider#576 and #609, fixed in 0.61.0). So do not narrow `kinds` or uninstall
the chart on a cluster with live CRs unless it runs oasgen-provider >= 0.61.0, and keep the
`orphan` annotation on every repository you mean to keep.

#### If the `Repository` CRD is stuck Terminating

If `kubectl get crd repositories.github.krateo.io -o jsonpath='{.status.conditions[?(@.type=="Terminating")].reason}'`
prints `InstanceDeletionInProgress`, every `Repository` CR is already marked for deletion, and the only
thing missing is its controller. The deletion is **pending, not cancelled**: once the controller comes
back (the RestDefinition re-created, or `helm upgrade` restoring the kind), it deletes every repository
whose CR is not annotated. Before you restore anything:

1. annotate every CR you want to keep with `krateo.io/deletion-policy: orphan`. This works on a CR that
   already has a `deletionTimestamp`, because the policy is read when the controller reconciles it;
2. on oasgen-provider before 0.85.2, check that none of them sets
   `krateo.io/management-policy: observe-delete`, which overrides it there (from 0.85.2 `orphan` wins);
3. only then restore the RestDefinition.

Measured on kind with oasgen-provider 0.60.0, using a local fake API that logged every request it
received. After the controller came back, the unannotated CR received 1 DELETE and the annotated one
received 0. oasgen-provider 0.61.0 and later refuse the CRD uninstall that leads to this state.

The status fields carry what the kinds that follow need: `full_name`, `clone_url`,
`ssh_url`, `html_url` and the `default_branch` a ruleset or a branch protection binds to.

```console
$ kubectl get repositories.github.krateo.io test-demo-destination -n krateo-system \
    -o jsonpath='{.status.full_name} {.status.default_branch}{"\n"}'
```

> **Why the examples use qualified resource names.**
> Every `kubectl` example here names the resource as `<plural>.github.krateo.io`
> (`repositories.github.krateo.io`, not `repository`). Some oasgen releases tag each generated
> kind **and** its `<Kind>Configuration` with the same category, the lowercase kind, so kubectl
> expands a bare singular such as `kubectl get label my-label` to both resources and fails with
> `error: you must specify only one resource`; without a name it silently lists both. A name
> whose plural equals its singular (`automatedsecurityfixes`) is affected the same way. The
> qualified plural resolves to exactly one resource on every oasgen release.

### When the repository already exists

A `Repository` CR finds its repository by organization and name only. If one is already there, the CR takes it over. No
condition says so. The only sign is that the annotation `krateo.io/external-create-succeeded` is missing: a CR
that created its repository has it.

Measured on oasgen-provider 1.24.0 (kind, fake GitHub, one run, 2026-12-26):

| Situation | What the controller does |
|---|---|
| New CR, the repository exists | Creates nothing, writes the settings of the CR over the existing ones, and reports `Ready=True`. The contents stay |
| That CR is deleted | **Deletes the repository**, although the CR never created it |
| Two CRs for the same repository, in two namespaces | They overwrite each other's settings again and again: 7 writes in about 10 minutes |
| One of those two CRs is deleted | **Deletes the repository with its contents.** The other CR then creates a new one without them, and reports `Ready=True` |

Visibility is never changed on an existing repository: a CR that says `private` for a public repository leaves it public and
still reports `Ready=True`. The default branch stays too, although the `PATCH` names it: the controller sends back the one it has
just read. A default branch changed on GitHub was not set back in 10 minutes, and the next `PATCH` carried the new one. A change
that falls between the read and the write of one pass was not tested. Measured on oasgen-provider 1.22.0 (kind, fake GitHub, one
run, 2026-12-27).

To look before you take one over, create the CR with both annotations:

```yaml
metadata:
  annotations:
    krateo.io/management-policy: observe
    krateo.io/deletion-policy: orphan
```

With `observe`, the controller wrote nothing, and `status.full_name` and `status.id` named the repository it found.
`Ready` can be `False` there, because the settings differ. Remove `management-policy` when you want the CR to manage
the repository, and keep `orphan` if deleting the CR must not delete it. Use one CR per repository in the whole cluster.
There is no setting yet that refuses to take over an existing repository. It is requested in
[oasgen-provider#1417](https://github.com/krateo-platformops/oasgen-provider/issues/1417), and for kinds whose create call
overwrites in [oasgen-provider#1402](https://github.com/krateo-platformops/oasgen-provider/issues/1402).

### When the token can no longer see the repository

GitHub answers `404` both for a repository that is gone and for a private one the token may not see. The controller reads
every `404` on a `Repository` as "does not exist". This happens, for example, after the App installation is limited to
selected repositories, or after a token is replaced by one with less access.

Measured on oasgen-provider 1.18.0 and 1.24.0 with the same results (kind, fake GitHub, 2026-12-26):

| Situation | What the controller does |
|---|---|
| Renamed at GitHub, still visible | Follows it: `status.name` changes, nothing is created |
| Renamed at GitHub, then no longer visible | **Creates a second repository** named `spec.name` 0.1 s after the first `404`. The CR points at the new one with `Ready=True`, and stays there when the original is visible again |
| Not renamed, no longer visible | Tries to create it and is refused with `422`: 6 attempts in about 32 s, again every 3 minutes, about 120 an hour per CR. `Ready=False`, reason `Creating`. Once visible again, the CR is `Ready` with the original repository |
| Really deleted | Creates it again, without its earlier contents |
| CR deleted while the repository is not visible | The CR is gone after about 2 s, and **the repository stays at GitHub** with no message |

The second repository never has the original's contents. The original is not changed.

To prevent the second repository, forbid creating once the CR is `Ready` for the first time:

```yaml
metadata:
  annotations:
    krateo.io/management-policy: "observe,update,delete"
```

With it, the controller sent no create in the case that otherwise makes a second repository (renamed, then no longer
visible) and reported `Ready=False`, reason `CreateWithheldByPolicy`. While the repository is visible, updates still work. Do not set it on a new CR, because then the repository is never created.
It also stops a deleted repository from being created again; remove the annotation if you want that. Deleting the CR
still deletes the repository; add `krateo.io/deletion-policy: orphan` to keep it.

Before you change what a token or an App installation may see, check which `Repository` CRs use it, and set the annotation
on them first. If a second repository exists already, compare `status.id` with the original's id before you delete either one.
A setting that creates once and never again is requested in
[oasgen-provider#1408](https://github.com/krateo-platformops/oasgen-provider/issues/1408).

## Publishing a chart tree — not this chart's job

Three kinds used to sit here: `GitRef`, `RepoContent` and `PullRequest`, composing a
create-a-branch → write-each-file → open-a-PR flow for the Autopilot blueprint builder.
The companion proxy plugin — whose only callers they were — went when they left the
publish chain.

Publishing is the frontend's job now, over an SCM-agnostic route:
`AUTOPILOT_PUBLISH_VIA_GIT_PROVIDER` defaults to `"true"` in the frontend chart's
`values.yaml` **and** its `values.schema.json`, so a fresh install publishes through a
`BuilderPublish` claim over `git-provider`; the `github.krateo.io` route is the explicit
`"false"` fallback. Configure publishing there, not here.

What each kind did, and exactly what bringing it back natively took, is written down, one
document per kind: [GitRef](./design-gitref.md), [RepoContent](./design-repocontent.md),
[PullRequest](./design-pullrequest.md). **All three have since returned** — natively,
without the plugin. `PullRequest` needs one `responseTransform` on the get verb that
flattens GitHub's head/base objects back to the branch strings the spec carries, with
`compareScope: updatable` to drop the create-only fields the PATCH can never fix.
`GitRef` needs a `requestTransform` for the `refs/` prefix plus a `dependentLookups` chain
that resolves the base HEAD sha for a sha-less create — the pre-call dependent read once
tracked as oasgen-provider **#120**, which landed in **0.36.0**. `RepoContent` relocates
`spec.branch` onto GitHub's `?ref` via a `fieldMapping`, canonicalizes the base64 `content`
and lifts `sha`/`html_url` to the root with `responseTransform`s, and drops a stale `sha`
on create with `requestTransform: del(.sha)` — the `status.sha` the update and delete
bodies need is auto-populated, so no pre-call read is required.

What is left in the chart is 35 native kinds and no runtime component at all.

## The other 34 kinds

`Repository` creates the destination; the other 34 kinds cover the rest of a repository's
and an organization's configuration. They share a shape — reference a
`<Kind>Configuration`, name the target with GitHub's own path parameters (`owner`/`repo`,
or `org`), set the fields, apply — and every verb of every one of them is native
([overview](./overview.md)).

Each has a sample at `chart/samples/test-<kind>.yaml`, lower-cased
(`test-teammembership.yaml`, `test-reporuleset.yaml`, …), whose header comment carries
that kind's gotchas. They all name the `krateo-blueprints` org and a `demo-destination`
repository, and they are validated against the deployed RestDefinition CRD rather than
run end to end against GitHub — no kind in this chart has ever reconciled against GitHub,
so the first apply of a kind is the real test. Point them at a scratch org.

One rule cuts across every group: **array order is part of the desired state.** Drift
comparison walks arrays positionally, so a reshuffled `rules`, `bypass_actors` or
`contexts` list reads as a change and is pushed back on the next reconcile. Webhook
`events` is the exception: GitHub keeps it as a set and returns it sorted, so the chart
declares it a set, and its order does not matter on oasgen-provider 0.62.0 or later.

### Access — who can reach what

| kind | what it manages | apply after |
|---|---|---|
| `Team` | an org team; GitHub derives its slug from `name` | — |
| `TeamMembership` | a user's role on a team (`member` / `maintainer`) | `Team` |
| `TeamRepo` | a team's permission on a repository | `Team` + `Repository` |
| `Collaborator` | one user's direct permission on one repository | `Repository` |
| `OrgMembership` | a user's membership of the organization | — |

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: Team
metadata:
  name: test-platform-engineering
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  org: krateo-blueprints
  name: platform-engineering
  description: "Platform engineering team, managed by Krateo"
  privacy: closed                              # `secret` (the default) is owners + members
  notification_setting: notifications_enabled
```

```console
$ kubectl get teams.github.krateo.io test-platform-engineering -n krateo-system \
    -o jsonpath='{.status.slug}{"\n"}'
```

- **There is no `team_slug` field on `Team`, on purpose.** GitHub derives the slug from
  `name` (`Platform Engineering` → `platform-engineering`) and every item verb addresses
  the team by it, so it is server-assigned and lands on `status.slug`. `TeamMembership`
  and `TeamRepo` take that **slug**, not the display name: name teams in already
  slug-shaped form, or read `status.slug` before writing the CRs that reference them.
- **Membership can be pending, and only some of it is observable.** A `TeamMembership`
  or `OrgMembership` for a user who is not yet in the org creates an invitation: the CR
  reconciles anyway and `status.state` reads `pending` until they accept. `Collaborator`
  is the exception — GitHub turns a non-member into a repository invitation that observe
  cannot see, so that CR stays not-Ready until acceptance.
- **Ask `Collaborator` for a permission at or above what the user already holds** through
  the org or a team. `status.role_name` reports the role GitHub computes, which can be
  higher; when it is, the CR never settles and the controller re-issues the PUT every
  reconcile.
- **`TeamRepo` carries both `org` and `owner`** — the first scopes the team, the second
  the repository. They usually hold the same value and are still two fields, because a
  team can be granted access to a fork owned outside the organization.

### Repository configuration — settings and protection

| kind | what it manages | apply after |
|---|---|---|
| `RepoRuleset` | a ruleset on one repository | `Repository` |
| `OrgRuleset` | a ruleset across the organization | — |
| `BranchProtection` | classic branch protection on one branch | `Repository`, with the branch committed |
| `RepoWebhook` | a webhook on one repository | `Repository` |
| `OrgWebhook` | one webhook for every repository in the org | — |
| `Environment` | a deployment environment and its branch-policy gate | `Repository` |
| `DeployKey` | a public SSH key granting git access to one repository | `Repository` |
| `Autolink` | a ticket-reference → URL rule | `Repository` |

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: RepoRuleset
metadata:
  name: test-demo-protect-main
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  owner: krateo-blueprints
  repo: demo-destination
  name: protect-default-branch
  target: branch
  enforcement: active
  bypass_actors:
    - actor_type: OrganizationAdmin     # takes no actor_id
      bypass_mode: always
  conditions:
    ref_name:
      include: ["~DEFAULT_BRANCH"]      # concrete ref — required because merge_queue is present
                                        # (a wildcard such as ~ALL would 422; ~DEFAULT_BRANCH is fine)
  rules:
    - type: non_fast_forward            # no parameters — a bare `- type:` entry
    - type: deletion
    - type: pull_request                # …but this one's parameters are all-or-nothing
      parameters:
        required_approving_review_count: 1
        dismiss_stale_reviews_on_push: true
        require_code_owner_review: false
        require_last_push_approval: false
        required_review_thread_resolution: true
    - type: merge_queue                 # all seven keys required; needs a concrete ref (see conditions)
      parameters:
        merge_method: SQUASH            # MERGE | SQUASH | REBASE
        grouping_strategy: ALLGREEN     # ALLGREEN | HEADGREEN
        check_response_timeout_minutes: 60
        min_entries_to_merge: 1
        min_entries_to_merge_wait_minutes: 5
        max_entries_to_merge: 5
        max_entries_to_build: 5
    - type: commit_message_pattern      # one of the five *_pattern rules
      parameters:
        operator: starts_with           # starts_with | ends_with | contains | regex
        pattern: "JIRA-"
        name: require-ticket-prefix     # optional human label; not the ruleset's name
        negate: false                   # optional
```

- **`parameters` is a union keyed by `type`.** Set only the keys belonging to that rule
  type — and, when the type has required keys, *all* of them: flattening the union drops
  GitHub's per-type `required` list, so the CRD cannot enforce it and a partial
  `pull_request` object is a `422`, not a silent ignore. Rules with no parameters are
  written as a bare `- type:` entry (e.g. `creation`, `non_fast_forward`,
  `license_compliance_scanning`). **Every rule type GitHub accepts is modelled**: 25 on
  `RepoRuleset` (including `code_coverage` and `code_quality`), 21 on `OrgRuleset`, where GitHub's
  org API refuses `merge_queue` and `license_compliance_scanning` (live probe, 2026-11-11). The
  branch-protection set, `merge_queue` and the five pattern rules were round-trip-verified
  live on 2026-11-03, and `code_scanning`, `copilot_code_review` and the four push rules on
  2026-11-04 — all on a **Team-plan** org, order preserved and casing verbatim (the pattern
  rules are **not** Enterprise-gated). Two types are modelled from GitHub's REST schema but
  were **rejected with a `422` on a Team-plan org's repository rulesets** and so could not
  round-trip there (see below): `workflows` and `license_compliance_scanning`.
- **`merge_queue` needs a concrete ref.** A ruleset carrying a `merge_queue` rule must set
  `conditions.ref_name` to a non-wildcard ref — `refs/heads/<branch>` or `~DEFAULT_BRANCH`,
  not `~ALL` — or GitHub rejects it with `422 Wildcard ref names are not supported when
  merge queue is enabled`. `tag_name_pattern` likewise belongs on a `target: tag` ruleset
  (GitHub rejects a tag rule in a branch-target ruleset).
- **The four push rules need `target: push`.** `file_path_restriction`,
  `max_file_path_length`, `file_extension_restriction` and `max_file_size` are only valid on
  a ruleset whose `target` is `push`; GitHub `422`s them on a branch- or tag-target ruleset.
  `file_path_restriction` and `max_file_size` also take an optional `ignored_file_paths`;
  when you omit it, GitHub echoes it back as `[]` on GET — harmless, because the drift
  comparison walks only the keys the CR declares, so an unset `ignored_file_paths` is not
  compared.
- **`workflows` and `code_scanning` take hand-supplied identifiers** — a workflow by
  `repository_id` + `path`, a code-scanning tool by name (e.g. `CodeQL`).
- **`workflows` and `license_compliance_scanning` were `422`-rejected on a Team-plan org.**
  Both are modelled (they are in GitHub's REST schema and a `422` is a loud, visible failure —
  the CR goes `Synced=False` with GitHub's message, not a silent drop), but on repository
  rulesets in a Team-plan org `workflows` returned `422 Invalid rule 'workflows': Invalid
  parameter workflows: Workflow error at index 0:` (even with a real workflow file and valid
  `repository_id`/`path`/`ref`/`sha`) and `license_compliance_scanning` returned `422 Invalid
  rule 'license_compliance_scanning':`. Not verified on Enterprise or at the org level.
- **Neither ruleset kind has a `ruleset_id` field.** GitHub assigns it on create; the
  provider carries it in `status.id` and binds get/update/delete from there. `OrgRuleset`
  additionally needs `conditions.repository_name` to say which repositories it covers —
  only the `repository_name` style is modelled (`~ALL` plus fnmatch patterns), not
  targeting by repository id or by org custom property.
- **`BranchProtection` is the pre-ruleset mechanism, and omitted controls mean OFF.** The
  create/update sends the explicit nulls GitHub requires for `required_status_checks`,
  `enforce_admins`, `required_pull_request_reviews` and `restrictions`, so a control left
  out is switched off rather than left alone. A CR that sets none of these controls needs
  oasgen-provider 1.8.6 or later (`enforce_admins` has no CRD default; below 1.8.6 the
  empty body skips the transform and GitHub answers 422). The branch
  must already have a commit — a protection `PUT` against an empty branch is a `404` —
  and `restrictions` is org-only. Write `contexts` (or `checks`, sorted by `context`) and
  `restrictions` sorted; the observed lists come back that way. Set **exactly one** of
  `required_status_checks.contexts` and `.checks` (`checks` entries are `{context, app_id}`;
  `app_id` pins the GitHub App): both, or neither, is GitHub's 422. oasgen-provider 1.8.4 and
  later refuse it at admission; older oasgen drops the rule silently and the 422 surfaces on the
  CR instead. Below 1.8.4 an invalid CR (both, or neither) is admitted, GitHub answers 422 and the CR shows `create failed: ... 422` and is never Ready, but the controller retries the create: measured 2026-12-05 on oasgen-provider 0.98.0, 46 refused PUTs per CR in about 7 minutes (about 6 per minute per invalid CR), which spends the token's GitHub rate limit; nothing is written (the read-back is 404 "Branch not protected"). Delete or fix such a CR promptly. On 1.8.4 every `BranchProtection` create and update also emits a Warning event,
  reason `UnmodelledKeysPresent` ("the vendor holds keys this CR does not express ... spec.required_status_checks: contexts",
  or `: checks` for a CR that sets `contexts`). For this kind it is **expected and harmless**: `contexts` and `checks`
  are two views of one list that GitHub derives from each other, GitHub refuses a PUT carrying both (422), and nothing
  is lost by not sending the other. Do not work around it, and do not declare the field partial: oasgen's partial-field
  merge would overlay GitHub's current value of the other key into the body and trigger that 422. Upstream tracks
  declaring derived keys as [oasgen-provider#1133](https://github.com/krateo-platformops/oasgen-provider/issues/1133).
  The same warning stays meaningful on other kinds (a webhook `config` key, say).
- **Webhook secrets sit in the CR in clear text, and the CR owns them.** `config.secret`
  is the HMAC key GitHub signs deliveries with and there is no Secret-backed field for it,
  so treat `RepoWebhook` / `OrgWebhook` CRs as sensitive — or leave it out and verify
  deliveries another way. The CR is **authoritative**: a secret set out-of-band (UI,
  Terraform) is cleared on the next config update, because the whole `config` map is re-sent
  and GitHub replaces it wholesale (the secret itself goes through an explicit mapping from chart
  0.16.2; with an older chart, oasgen-provider 1.0.1 and later drop it even when the CR carries it). Set it in `spec.config.secret` and do not rotate it
  elsewhere.
- **These kinds own their object/array fields wholesale.** For `RepoRuleset`, `OrgRuleset`,
  `BranchProtection`, `RepoWebhook` and `OrgWebhook`, an update re-sends the *whole* value of
  each managed object/array, so anything added out-of-band that the CR cannot express (a
  ruleset rule of an unmodelled type, a UI-set branch-protection sub-control) is deleted on the
  next reconcile. Do not mix CR-managed and hand-managed state on the same ruleset / protection
  / webhook — see
  [configuration → Updates send whole values](./configuration.md#updates-send-whole-values--what-a-cr-owns).
  (`Environment` is different: its protection-rule PUT is a **merge**, so a key the CR omits is
  left untouched — see its entry below.)
- **`DeployKey` and `Autolink` are immutable.** GitHub has no update endpoint for either;
  to rotate a key or change an autolink prefix, delete the CR and create a new one.
- **`Environment`'s two `deployment_branch_policy` booleans must disagree** —
  GitHub `422`s if both are true or both false — and `custom_branch_policies: true` is
  what makes a `DeploymentBranchPolicy` possible at all. `reviewers` takes numeric user
  and team ids, not logins. GitHub returns `reviewers`, `wait_timer` and
  `prevent_self_review` only nested under the `anyOf`-typed `protection_rules` array, so the
  get verb carries a responseTransform that flattens them back to the top-level PUT shape:
  they are **observed and reconciled**, and a reviewer removed in the UI is restored. Write
  `reviewers` sorted by `(type, id)` (the transform sorts them and the comparison is
  positional). **Omission keeps, explicit clears** (verified live): the protection-rule PUT is
  a merge, so a CR that omits `reviewers` / `wait_timer` / `prevent_self_review` leaves the
  out-of-band value alone and does not reconcile it; set a field to take ownership, and send
  `reviewers: []` / `wait_timer: 0` to actively clear. **Set `prevent_self_review: true` only
  together with a non-empty `reviewers` list** — GitHub carries it inside the required-reviewers
  rule, so with no reviewers it stores nothing and a CR that set it true re-applies forever
  (never converges); a CEL rule refuses that combination at admission, enforced from oasgen-provider
  1.8.4 (measured 2026-12-05) and dropped silently on older oasgen (for the BranchProtection contexts/checks rule the retry cost there is stated under `required_status_checks` above). The
  `User` reviewer path is verified live; the `Team` path is modelled identically but was not
  live-tested (the test org had no teams).

### CI/CD — variables, runners, deployment gates

| kind | what it manages | apply after |
|---|---|---|
| `ActionsVariableRepo` | a plaintext Actions variable on one repository | `Repository` |
| `ActionsVariableOrg` | an org-wide plaintext Actions variable | — |
| `EnvironmentVariable` | a plaintext variable scoped to one environment | `Environment` |
| `RunnerGroup` | an organization self-hosted runner group | — |
| `DeploymentBranchPolicy` | which branches or tags may deploy to an environment | `Environment` with `custom_branch_policies: true` |
| `Workflow` | the enabled state of a committed workflow file | the file committed in the repository |

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: ActionsVariableRepo
metadata:
  name: test-demo-registry-var
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  owner: krateo-blueprints
  repo: demo-destination
  name: KRATEO_REGISTRY
  value: ghcr.io/krateo-blueprints
```

- **Variables are not secrets.** GitHub stores and returns `value` verbatim — which is
  exactly why these kinds are expressible at all — so nothing on this path is encrypted.
  Never put a token or password in one. Actions, Dependabot and Codespaces *secrets* are
  absent from the chart on purpose: they need a LibSodium sealed box computed
  client-side, which a RestDefinition cannot do ([overview](./overview.md)).
- **For the variable kinds `name` is identity, not a label.** It is the create-body field
  and the `{name}` path segment at once, so editing it does not rename the variable — it
  points the CR at a different one, which the controller then creates. Delete and
  recreate to rename. `RunnerGroup` is keyed by the id GitHub assigns instead, so *its*
  `name` is renamable in place.
- **Membership lists are create-only.** `ActionsVariableOrg`'s `selected_repository_ids`
  and `RunnerGroup`'s `selected_repository_ids` / `runners` are never echoed on read, so
  they are not compared and editing them later does nothing. Adjust them through the
  sub-resources `status.selected_repositories_url` and `status.runners_url` point at.
- **The environment-scoped kinds do not create the environment.** `EnvironmentVariable`
  `404`s against an environment that does not exist, and `DeploymentBranchPolicy` `404`s
  — not a validation error — against one without `custom_branch_policies: true`. Apply
  `Environment` first.
- **`DeploymentBranchPolicy` does not adopt a pattern that already exists.** For a `name`
  the environment already has, GitHub answers the create with `303 See Other` pointing at
  the policy *list*. The CR never gets a `status.id`, so the controller never reads or
  writes that policy: later spec edits are not applied. What the CR reports depends on the
  oasgen-provider version (measured against real GitHub on 0.67.0, 0.69.0, 0.70.0 and 0.71.0):
  - **Below 0.70.0** the controller follows the redirect, reads the list as the created
    policy, and the CR reports `Ready=True` with no `status.id` and no error
    (oasgen-provider#682).
  - **On 0.70.0** the redirect is refused and the CR reports
    `Ready=False/NoIdentifierRecorded`, with a `Warning` event naming the redirect. The
    controller still sends the create again on every resync, about every 3 minutes. GitHub
    refuses each repeat the same way, so no duplicate appears, but the `Warning` repeats and
    `Synced` flips between `ReconcileError` and `ReconcileSuccess` (oasgen-provider#696).
  - **From 0.71.0** the create is sent once. The CR stays `Ready=False/NoIdentifierRecorded`
    and `Synced=False/ReconcileError`. The controller re-checks it a few times after each
    resync and logs *"Cannot observe external resource"* each time, without calling GitHub.
    The state does not clear by itself, because the CR cannot be attached to the existing
    policy. What deleting such a CR does has not been measured. The condition's own message
    warns that the policy on GitHub may then be left unreferenced, so decide which side owns
    the policy before you delete anything.

  Check that `status.id` is set after applying. If it is not, see [Verify](#verify) for the
  query that finds such CRs on every version.
- **`Workflow` does not create a workflow.** No kind in this chart writes files, so
  `.github/workflows/…` has to be committed by whatever else pushes into the repository;
  name it in `workflow_id` once it is there. What the CR owns is the enabled state:
  create switches it on, deleting the CR switches it off, and a workflow somebody
  disables in the UI is switched back on at the next reconcile.

### Work tracking — issues, releases, deployments

| kind | what it manages | apply after |
|---|---|---|
| `Label` | a repository label | `Repository` |
| `Milestone` | a milestone; its number lands on `status.number` | `Repository` |
| `Issue` | an issue; its number lands on `status.number` | `Repository` (+ `Label` / `Milestone` if referenced) |
| `PullRequest` | a pull request; its number lands on `status.number` | `Repository` (+ the head branch must exist and differ from base) |
| `Release` | a release, creating its tag if absent | `Repository` |
| `RepoDeployment` | an immutable deployment record | `Repository` (+ `Environment` if the target is gated) |

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: Issue
metadata:
  name: test-demo-issue
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  owner: krateo-blueprints
  repo: demo-destination
  title: "Review the generated blueprint chart"
  body: "Authored by Krateo. Check values.schema.json before the first release tag."
  labels:
    - krateo/blueprint       # create-only, like assignees and milestone
  # milestone: 1             # a Milestone CR's status.number, not its title
```

- **Numbers are server-assigned.** `Issue` and `Milestone` get theirs from GitHub on
  create, and get/update/delete address the resource through `status.number` — there is
  no `issue_number` or `milestone_number` field to set.
- **`Issue`, `RepoDeployment` and a draft `Release` can be created twice.** GitHub assigns their identifier and accepts an identical second create.
  Measured 2026-11-14, sending the same body twice gave two issues, two deployments, and two
  drafts with the same `tag_name`. A published `Release` is refused by `tag_name`, and every
  other POST kind in the chart refused its duplicate. Three routes made the controller send a
  create again, each closed in a different release:
  - **Below 0.68.0:** a create that reached GitHub but then lost the status write after it
    (oasgen-provider#676).
  - **Below 0.70.0, 0.68.0 included:** a lost status write left the CR with no record that a
    create had started, so the next pass created again (oasgen-provider#692). Another
    provider measured duplicates from this on 0.69.0. 0.68.0 and earlier run the same code
    but were not measured separately.
  - **0.69.0 and 0.70.0:** a CR left without an identifier is refused by the controller, and
    that refusal triggers a fresh create on every resync (oasgen-provider#696). Measured on
    `DeploymentBranchPolicy`, where GitHub refuses the repeat. For these three kinds each
    repeat would leave another object (derived from the controller's code, not measured on
    these kinds).

  **Use oasgen-provider 0.71.0 or later**, the first release with all three closed. A CR can
  still be left without an identifier; the query under [Verify](#verify) finds such a CR on
  every version, and it should be compared against GitHub before acting on it.
  **Upgrading does not remove a duplicate an earlier version already created**, and no CR
  mentions it. The CR ends up tracking one of the objects, and the other is left on GitHub.
  If these kinds ran on any version below 0.71.0, compare the issues, deployments and draft
  releases on GitHub against your CRs.

  **A fourth route is open on every oasgen-provider release before 0.76.0.** It is in how
  rest-dynamic-controller and unstructured-runtime, the library it is built on, handle a
  failed create, not in the three fixes above. Sometimes GitHub creates the object but the controller never gets a success
  back (a 5xx, a timeout or a reset connection). The same happens when the success does
  arrive but the controller then fails to process it: the body cannot be read, or the
  identifier cannot be written to status. Either way the controller records the create as
  failed and sends it again. The check that would look for the object first does not run once
  a failure is recorded. The controller retries up to `REST_CONTROLLER_MAX_ERROR_RETRIES`
  times (default 5), so a single CR can send up to six POSTs. For these three kinds, each one
  GitHub accepts leaves another object.
  - **Where this is established:** read in the source of unstructured-runtime v1.18.0, which
    0.71.0 and 0.73.0 ship. The oasgen-provider maintainers read the same rule in every
    runtime version back to v1.9.0 (oasgen-provider 0.60.0).
  - **Measured once, on another provider,** with oasgen-provider 0.73.0 and a test vendor
    that stored the create and then answered 500: six POSTs. **Not measured on a GitHub
    kind.**
  - **When it happens:** only when GitHub commits the create and the controller then does not
    get, or cannot process, the answer, so it is rarer than a plain error.
  - **Nothing on the CR shows it.** If a later attempt gets its answer, the CR tracks that
    object and reports healthy, and the earlier objects stay on GitHub with nothing pointing
    at them. If no attempt does, the CR has no identifier, and [Verify](#verify) finds it.
  - **oasgen-provider 0.75.0 does not close it.** 0.75.0 ships unstructured-runtime
    v1.22.0, which checks whether the object exists before sending a create again. But
    rest-dynamic-controller 0.75.0 reports every create error as "nothing was sent", and
    the runtime takes that as safe to send again, so the check never runs. In source:
    `restResources.go:1790` returns `CreateResult{}`, whose `Requested` is false, and
    `worker.go:1322` then records the create as failed. Measured on kind on 2026-11-16 with
    0.75.0 and an `Issue` whose create GitHub refused with 404, so nothing was created:
    each attempt was recorded as failed in the same second it started and sent again, and
    the CR never reached `CreateOutcomeUnknown`. Another provider measured the lost
    answer itself on 0.75.0 (azuredevops-provider-kog, a create that timed out on the
    controller's side): 2 of 8 trials hit it, and both sent the create again about 2 s
    later with no existence check in between, leaving two objects for one CR. The same
    trial on 0.74.0 left 2, 3 and 2 objects.
  - **oasgen-provider 0.76.0 closes it** (oasgen-provider#747, fixing #746, for both
    triggers above). A create whose outcome is unknown is no longer sent again. The CR stops
    at `Ready=False/CreateOutcomeUnknown` and waits for a person instead. Measured on kind on
    2026-11-16 with 0.76.0 and the same 404 `Issue` trial: each CR sent one POST and reached
    `CreateOutcomeUnknown` within 5 s, and sent nothing more over the next 200 s, with the
    repository by then in place. **Use oasgen-provider 0.76.0 or later for these three
    kinds.** The cost is that a CR in this state needs you; see
    [a CR stuck after an unknown create](#a-cr-stuck-after-an-unknown-create) under Verify.
  - **On releases before 0.76.0, to limit the repeats**, set
    `REST_CONTROLLER_MAX_ERROR_RETRIES` lower in the oasgen-provider chart's `rdc.env`. That
    setting reaches every generated controller, so each of them also gives up sooner on any
    other failing event.

  If these kinds ran on any release before 0.76.0, compare the issues, deployments and draft
  releases on GitHub against your CRs: upgrading does not remove a duplicate already made.
- **`PullRequest` has no delete verb and no close-from-spec.** `state` is PATCH-body-only,
  so it never becomes a spec field. Merge or close the PR on GitHub, then delete the CR.
  Deleting the CR keeps the pull request on GitHub; from oasgen-provider 1.8.0 it releases the
  finalizer at once even for a stuck create, with a `DeleteNotDeclared` event (before 1.8.0 a
  stuck one was held at `DeletionWaitsOnCreateOutcome`; measured on 1.7.0).
- **`PullRequest.status.merge_commit_sha` means a test commit until `status.merged` is
  true.** Before the merge it is GitHub's test merge commit: it can change as the base
  branch moves, and it is null while GitHub computes mergeability. Once `merged` is true it
  is the commit that landed on the base branch: the merge commit, the squash commit, or the
  last rebased commit, depending on the merge method. Status refreshes only while the CR
  keeps being observed. Gate on `merged == true` before reading it (`merged_at` is set at
  the same time). It is status-only: it is never part of an update.
- **A `PullRequest` without `status.number` looks for an OPEN pull request only.** A new CR,
  or one whose status was lost, finds its pull request by listing the repository's open
  pull requests and matching `head` and `base`. GitHub allows one open pull request per
  pair, so at most one can match. Closed and merged pull requests are not listed.
  - `spec.sort` (`created`, `updated`, `popularity`, `long-running`) and `spec.direction` (`asc`,
    `desc`) are optional. They are sent on this list request through an explicit `requestFieldMapping`
    on the findby verb, which keeps them working on oasgen-provider 1.9.0, where same-named auto-fill stops. They only reorder it. The walk reads
    every page, so they cannot exclude a pull request. There is no default: leave them out and GitHub
    applies its own order. GitHub's own text says `long-running` also limits the results to pull requests open for more than a month; a pull request opened seconds earlier was still listed with `sort=long-running` on 2026-12-07 (one probe; the older-than-a-month half was not tested, [#203](https://github.com/krateo-blueprints/github-provider-kog/issues/203)). They take effect only while the pull request is being found (on create or adopt). Changing them on an existing PullRequest has no effect. From oasgen-provider 1.8.1 it is reported as Ready=False with reason SpecChangeOutsideCompareScope, and reverting the change clears it. that state is classified as terminal ([Held Ready reasons](#held-ready-reasons-classified-terminal)).
  - Up to chart 0.14.0 the list included them, so a new CR for a pair that had an older
    closed or merged pull request adopted that old one. It reported Ready with the old
    number, and the pull request it was written for was never opened. A create that never
    reached GitHub was recorded as succeeded. Reusing a branch name (for example
    `builder/<repo>`) was enough to cause it.
  - Measured on kind with oasgen-provider 0.80.0 on 2026-11-17, open-only against the
    old listing, on one repository with branches that already had pull requests:

    | case | listing all pull requests (≤ 0.14.0) | listing open ones (0.15.0) |
    |---|---|---|
    | new CR; the pair has a closed PR | adopted it, opened nothing | opened its own PR |
    | new CR; the pair's only PR is merged | adopted the merged PR | GitHub refused the create (`422 No commits between main and …`) |
    | create never reached GitHub; 2 closed PRs | adopted the newest, recorded the create as succeeded | `CreateOutcomeUnknown`, adopted nothing |
    | own create landed; 1 closed PR besides | adopted its own open PR | adopted its own open PR |

    After adopting a closed pull request, the controller sent `PATCH` requests to it.
    GitHub refused every one (`422`: the base of a closed pull request cannot change), so
    no pull request was edited, but the CR's request did include them.
  - **The cost:** a CR that loses `status.number` after its pull request was merged can
    no longer find it. It tries to open a new one, and GitHub refuses a pull request whose
    head has no commits beyond base. The CR stays at `Ready=False` with `422` in its
    `Synced` message and retries the create: 16 times in the first 4 minutes in the
    measurement, then about once every 3 minutes. Nothing is created. If the branch has
    gained commits since the merge, a new pull request does open, for those commits.
    Delete such a CR, or keep its status (an in-place upgrade does).
- **`Issue` has no delete verb**, because GitHub's REST API cannot delete an issue.
  Deleting the CR only stops Krateo tracking it, and like `PullRequest` it cannot be
  closed from its spec: `state` is update-body-only, so it is not a spec field. Close the
  issue on GitHub, then delete the CR. From oasgen-provider 1.8.0 deleting a stuck `Issue` CR
  releases the finalizer at once (`DeleteNotDeclared`), but its create outcome can never be
  checked and re-applying it can make a duplicate issue, so verify on GitHub first (see
  [On oasgen-provider 1.8.0](#on-oasgen-provider-180)).
- **Some fields are create-only and quietly stay that way**: an `Issue`'s
  `labels`/`assignees`/`milestone` (GitHub returns them as objects rather than the
  strings and numbers it accepts, so comparing them could only produce an update that
  changes nothing), `issue_field_values` (create-time only: GitHub returns `issue_field_id`, `issue_field_name`, `data_type` and `value` where the request takes `field_id` and `value`) and `assignee`/`type`/`parent_issue_id`, a `Milestone`'s `due_on` (GitHub keeps the day and re-times it to
  midnight in the token account's timezone, so what `GET` returns is not what was
  written — read `status.due_on` to see what it stored), and a `Release`'s
  `generate_release_notes`, `discussion_category_name` and `make_latest` (set once, at create). A `Release`'s `name`, `body`, `draft` and `prerelease` *are*
  compared and pushed.
  `issue_field_values` takes, for each `value`, a string, a number or a list of strings, as GitHub
  accepts. The CRD (measured on oasgen-provider 0.98.0, 1.8.2 and 1.8.3) also admits an object or a boolean, which GitHub refuses with 422:
  such an Issue stays `Ready=False` with reason `Creating` and the 422 in its message, and the
  controller retries the create in bursts of 6 every resync (about 120 requests an hour per Issue)
  until the CR is deleted ([krateo-platformops/oasgen-provider#768](https://github.com/krateo-platformops/oasgen-provider/issues/768)); each attempt counts against the GitHub rate limit. To correct the value, delete
  the Issue CR and create it again with a valid value (Issue has no delete verb, so deleting the CR removes
  nothing on GitHub).
  Editing `issue_field_values` after creation is never sent to GitHub. How it shows depends on the
  oasgen-provider version: from 1.8.1 it is reported as `Ready=False`/`SpecChangeOutsideCompareScope`
  until the edit is reverted; before 1.8.1 (measured on 0.98.0) the Issue stays
  `Ready=True`/`Available` and nothing reports that the edit had no effect. Measured 2026-12-05 on
  oasgen-provider 0.98.0 and 1.8.3 (a fake GitHub saw no request carrying the field on either).
  The `SpecChangeOutsideCompareScope` state is classified as terminal; see
  [Held Ready reasons](#held-ready-reasons-classified-terminal).
- **`Label`'s `name` is its identity, and `color` is lower-case hex without the `#`.**
  `"D73A4A"` reads as permanent drift because GitHub echoes it lower-cased, and editing
  `name` is not a rename — GitHub renames through a second `new_name` body field the CR
  cannot carry, so it creates a *second* label and orphans the first.
- **`RepoDeployment` is an immutable record.** GitHub has no update endpoint for one, which
  is why the kind uses `compareScope: identifiersAndStatus`: editing the spec changes
  nothing, and deploying again means applying a new CR. Keep `auto_merge: false` (the
  CRD default, deliberately against GitHub's own `true`) — left true, a ref behind the
  default branch is merged instead of deployed and GitHub answers `202` with no
  deployment, so no id, so nothing observable.

### Governance — org-wide policy

| kind | what it manages | apply after |
|---|---|---|
| `CustomProperty` | an org custom-property definition | — |
| `RepoCustomPropertyValue` | one org custom property on one repository | `Repository`, `CustomProperty` |
| `RepoTopics` | the whole topic set of one repository | `Repository` |
| `CodeSecurityConfig` | an org code-security baseline | — |
| `AutomatedSecurityFixes` | Dependabot security updates on a repository | `Repository` |

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: CustomProperty
metadata:
  name: test-demo-tier
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  org: krateo-blueprints
  property_name: service-tier
  value_type: single_select
  description: "Operational tier of the service this repository holds"
  allowed_values: [tier-1, tier-2, tier-3]
  default_value: tier-3
  required: true
  values_editable_by: org_actors
```

- **A `CustomProperty` takes over a definition that already exists in the organization.** If one with the same name is there, the CR
  replaces it with its own spec, and deleting the CR deletes it together with its values. There is no refusal for this yet
  ([oasgen-provider#1402](https://github.com/krateo-platformops/oasgen-provider/issues/1402)). To look first, create the CR with the
  annotation `krateo.io/management-policy: observe`: nothing is written, and the name is free only if the CR says
  `Ready=False` with reason `CreateWithheldByPolicy`. A token without the necessary rights can get the same answer, so check that too.
  To keep the definition when the CR is deleted, set `krateo.io/deletion-policy: orphan`.
- **`CustomProperty`'s `PUT` is an upsert**, so create and update are the same call:
  editing `allowed_values`, `required` or `default_value` reconciles straight back onto
  the definition. Deleting the CR removes the definition **and the values set on every
  repository in the org**.
- **`CodeSecurityConfig` defines a baseline, nothing more.** Attaching it to repositories
  and making it the org default are separate GitHub actions on an existing configuration
  rather than fields of it, and are not modelled. Keep the toggles consistent with
  `advanced_security`: secret scanning, push protection and code-scanning default setup
  are GHAS features, and enabling them alongside `advanced_security: enabled` — the shape
  of GitHub's own "GitHub recommended" configuration — is the combination observed to
  round-trip unchanged. A value GitHub does not store exactly as sent is permanent drift
  and a `PATCH` on every reconcile. Without GHAS licences, set
  `advanced_security: disabled` and leave the GHAS-gated toggles at `not_set`;
  `not_set` means "leave the repository's own setting alone".
  Every toggle in GitHub's create and update bodies is modelled except `code_security`,
  `secret_protection` and the four `*_options` blocks (reasons in the asset). The chart
  copies none of GitHub's create-time defaults: a toggle left out of the CR gets GitHub's
  default on create and is not compared afterwards.
- **`AutomatedSecurityFixes` has no settings — its existence is the desired state.**
  Deleting the CR turns Dependabot security updates back off, and turning them off in the
  UI is reverted at the next reconcile. `status.paused` reports Dependabot's own back-off
  on a repository whose security PRs nobody merges: reported, never fought.
- **There is no `VulnerabilityAlerts` kind**, deliberately. Its `GET` returns `404` when
  the feature is off and `204` with no body when it is on, so no response exists for a
  status schema to be derived from. `AutomatedSecurityFixes` is covered precisely because
  its `GET` does return a body (`enabled`, `paused`) ([overview](./overview.md)).

#### `RepoCustomPropertyValue` — one property of one repository

A `CustomProperty` defines a property for the organization; a `RepoCustomPropertyValue` sets that property on one
repository. **One CR per property per repository** (spec `owner`, `repo`, `property_name`). Apply it **after** the
`Repository` it names and after the `CustomProperty` that defines the property.

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: RepoCustomPropertyValue
metadata:
  name: test-demo-service-tier
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  owner: krateo-blueprints
  repo: demo-destination
  property_name: service-tier
  value: tier-1          # a string; for a multi_select property use `values: [a, b]` instead
```

Set **exactly one** of `value` and `values`; the CRD refuses both together and neither
(`set exactly one of value (a string) or values (a list of strings)`, enforced at admission from oasgen-provider 1.8.4).

| GitHub property type | field | notes |
|---|---|---|
| `string`, `single_select`, `true_false` | `value` (string) | a `true_false` value is the string `"true"` or `"false"` |
| `multi_select` | `values` (list of strings) | `uniqueItems`: the API server refuses a duplicate, as GitHub does |

How it behaves, measured against GitHub on 2026-12-08 (a scratch test org, one throwaway private repository, deleted afterwards)
and on oasgen-provider 1.11.0 (kind, fake GitHub):

- **Create and update are one `PATCH`** of `/repos/{owner}/{repo}/properties/values`, and GitHub merges: the properties a
  request does not list are left untouched, so two CRs for two properties of one repository do not interfere. A
  `requestTransform` wraps the flat spec into GitHub's `{properties: [{property_name, value}]}`.
- **Property names are case-insensitive at GitHub.** A write maps the name to the schema's spelling and the listing returns
  that spelling, so a CR may write `property_name` in any case; the kind matches it with `identifierComparison: caseFold`
  and adopts the existing value without a write. Owner and repository names are case-insensitive too.
- **Order in `values` does not matter.** GitHub returns `multi_select` values sorted, and oasgen compares `values` as a set
  (`uniqueItems: true`), so an unsorted `values: [z, x, y]` is sent once and then left alone (0 further `PATCH`es in 360 s).
- **Unset properties are omitted** from GitHub's listing (not listed as `null`), which is how the controller sees a value
  as absent. The listing is one unpaged array: 12 of 12 values came back in one response, with no `Link` header.
- **Delete unsets the value.** Deleting the CR sends the same `PATCH` with `value: null` (GitHub answers 204, also when the
  value is already unset), and the CR is gone within seconds. Other properties are untouched. The organization's
  definition is not touched: that is the `CustomProperty` CR. To keep the value on GitHub, annotate the CR with
  `krateo.io/deletion-policy: orphan` before deleting it (see
  [Keeping a repository when its CR is deleted](#keeping-a-repository-when-its-cr-is-deleted) for how the annotation works).
- **An archived repository accepts writes** (204), so a CR for an archived repository converges like any other. A repository
  that does not exist answers 404.
- **A value removed directly on GitHub comes back.** The next resync finds it absent and re-sends it: one `PATCH`, then
  nothing. That took 10 s on oasgen-provider 1.8.6 and 173 s on 1.11.0, so it is bounded by one resync interval (about
  3 minutes). While it is absent the CR reports `Ready=False` (reason `Creating`) for one observe, so anything waiting on
  its Ready condition sees a brief flap.
  The CI layer `cpv` (`hack/oasgen-validate/cpv`, [oasgen-validation](./oasgen-validation.md)) measures the restore against
  a fake GitHub that behaves as measured: a value changed out of band is put back by exactly one `PATCH`, a value unset out
  of band by exactly one `PATCH`, an edit of a different property that no CR owns causes none, and nothing is re-sent while
  the value agrees.
- **Two CRs for the same repository and property are a user error.** Both report `Ready=True` while the value
  flips between them; nothing in the CRs shows the conflict.

**What a refused value looks like.** GitHub answers 422, keeps the old value, and the controller keeps retrying. **Watch
`Synced`, not only `Ready`:**

| | `Ready` | `Synced` |
|---|---|---|
| a new CR whose first value is refused | `False`, reason `Creating` | `False`, reason `ReconcileError`: `create failed: the external system did not commit the create: unexpected status: 422` |
| a CR that worked before, changed to a refused value | stays **`True`** | `False`, reason `ReconcileError`: `update failed: unexpected status: 422: invalid status code: 422` |

GitHub's own sentence is never on the CR: oasgen-provider keeps vendor text off the resource on purpose and writes it only to the
controller's log (`Vendor rejected the request`). A composition that contains the CR is `Ready=False` in both cases and names
the child. Measured 2026-12-22 with chart 0.26.0 on oasgen-provider 1.18.0, against a fake GitHub that answers with the texts below.

GitHub's refusals, quoted from the live probes (all HTTP 422):

| Cause | GitHub's message |
|---|---|
| a property the organization has not defined | `Unexpected property '<name>'` |
| a value outside a `single_select` or `true_false` property's allowed values | `Value '<value>' is not allowed for property '<name>'` |
| a value that does not match a string property's regular expression | `Property '<name>' must match regular expression <regex>` |
| a duplicate inside `values` | `Property '<name>' values must be distinct` |
| a list sent to a single-valued property | `Property '<name>' values must be strings` |
| a string sent to a `multi_select` property | `Property '<name>' value must be a list of strings` |
| the same property twice in one request (not reachable from this kind: one property per CR) | `Updated properties must be unique, found duplicates: <name>, <name>` |

**Delete the value CRs before their `CustomProperty`.** When an organization property definition is deleted, GitHub drops
its value from every repository, and a later `PATCH` for that property (which is what deleting a value CR sends) is refused
with 422 `Unexpected property`. The kind declares `absenceIsAuthoritative` (`lookupIsComplete`: GitHub lists every value in
one call; `matchFieldsAreImmutable`: `property_name` is the identifier), but in released oasgen-provider the block is read
only on create recovery, after a create whose outcome is unknown or whose refusal is unconfirmed; our measurements do not
exercise that path. Delete verification queries a `get` verb only, and this kind cannot have one. Until the
oasgen-provider release that carries
[oasgen-provider#1236](https://github.com/krateo-platformops/oasgen-provider/issues/1236) (delete verification falls back to
`findby`), a value CR deleted after its `CustomProperty` therefore hangs on that 422 and keeps retrying. Re-creating the
`CustomProperty` releases it (measured: the CR was released 60–72 s after the schema was back, in two runs). The block is declared now so
that the fix takes effect with no chart change.

Not measured: a property whose `values_editable_by` is `org_actors` written with a repository-only token, and a `required`
property (which applies to every repository of the organization).

#### Tags: key=value custom properties, and `tag-check`

A tag with a value (`team=core`, `cost-centre=1234`) is a GitHub **custom property**. Only repositories have them: teams,
webhooks and runner groups have no key=value tags on GitHub. For a label without a value use `RepoTopics` (below).

The mapping:

| tag | kind | how many |
|---|---|---|
| the key, with its type and allowed values | `CustomProperty` | one per key and organization |
| the value of that key on one repository | `RepoCustomPropertyValue` | one per key and repository |

What GitHub stores, from GitHub's page "Managing custom properties for repositories in your organization" (not re-measured
here): a key uses only `a-z A-Z 0-9 _ - $ #` and has at most 75 characters; a value is printable ASCII except the double quote
and has at most 75 characters. A tag that does not fit must be refused where you see it, never shortened or changed on the
way: a changed key or value is a different tag. GitHub compares property names case-insensitively (measured, see above), so
`Team` and `team` are one key.

Order and tokens:

1. **Definitions before values.** Apply the `CustomProperty` CRs first; a value for a key the organization has not defined is
   refused with 422 `Unexpected property`.
2. **Delete values before their definition.** Deleting a definition drops the value on every repository, and a value CR
   deleted afterwards hangs on the 422 (see the note under `RepoCustomPropertyValue`).
3. **Who may write values.** A definition has `values_editable_by`. `org_actors` lets only the organization's actors write
   values; `org_and_repo_actors` also lets repository actors. When the token that writes the values is a repository-level
   token, set `org_and_repo_actors` (GitHub's documented meaning; this repo has not measured a repository-only token against
   `org_actors`).
4. **Two token permissions.** Definitions need the organization permission for custom properties (admin); values need the
   repository permission for custom properties (write). Fine-grained tokens name them "Custom properties".

> **WARNING: who can read the tags.** On a **public** repository anyone can read its tags. On a private or internal
> repository, anyone with read access can. Do not put customer names, cost centres or personal data in the tags of a public
> repository.

**Checking what GitHub really carries.** `hack/tag-check.py` is read-only (GET only, Python 3 standard library). It reads the
organization's definitions, the values of all repositories and the repository list, and compares them with a file of expected
tags. It works for any organization and any keys.

```sh
# expected.json: {"repo-name": {"key": "value" | ["v1", "v2"] | null}}   (null = must be unset)
cat > expected.json <<'EOF2'
{"service-a": {"team": "core", "stack": ["go", "helm"], "legacy": null}}
EOF2
GH_TOKEN=... python3 -I hack/tag-check.py --org ORG --expect expected.json
GH_TOKEN=... python3 -I hack/tag-check.py --org ORG --report        # only list the tags, compare nothing
```

The token is read from `GH_TOKEN` or `GITHUB_TOKEN`, never from an argument, never printed, and sent only to the host of
`--api-url` (default `https://api.github.com`; for GitHub Enterprise Server give `https://HOST/api/v3`; https only). A redirect
or a `Link` next page on another host is refused. `--json` prints the result as JSON.

Per repository and key it prints `OK`, `MISSING` (unset), `DIFFERENT` (expected and actual), `NOT DEFINED` (the organization
has no definition for the key; an expected `null` is `OK` then), `REPO NOT FOUND` (the repository does not exist, **or the token cannot see it**) or
`CANNOT STORE` (the expected key or value does not fit GitHub's limits above). A `multi_select` value compares as a set; key
and repository names compare case-insensitively, values exactly. It always ends with the number of repositories and keys
checked, and warns when a repository that carries tags is public.

| exit | meaning |
|---|---|
| 0 | every expected tag is there |
| 1 | at least one difference |
| 2 | could not check: HTTP error (including 403 and 404 on the values list), bad token, malformed answer or input, empty expectation. Never read as OK or as MISSING |

`hack/tag-check-test.py` tests it with no network (the HTTP function is injected) and runs in CI in the `kinds-selectable`
job. It covers each verdict, two-page pagination, a foreign-host next link, a redirect, 403, malformed JSON, the token never
appearing in output, and that only `GET` is used, and it shows by mutation that a broken comparison, pagination or error
handling makes a test fail. Run once, read-only, against a real organization without definitions. Not measured: real tags with
values, and GitHub Enterprise Server.

#### `RepoTopics` — the topic set of one repository

A `RepoTopics` CR holds the **complete** topic set of one repository: **one CR per repository** (spec `owner`, `repo`,
`names`). Apply it **after** the `Repository` it names. GitHub has a single write, `PUT /repos/{owner}/{repo}/topics`, which
replaces the whole set, so create, update and delete are that one call; the `Repository` kinds carry no topics field.

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: RepoTopics
metadata:
  name: test-demo-destination-topics
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  owner: krateo-blueprints
  repo: demo-destination
  names:          # a set: any order
    - platform
    - krateo
    - kubernetes
```

The CR owns the whole set: a topic added on GitHub is removed again at the next resync, and a topic removed on GitHub is put
back. To manage a repository's topics from several places, do not use this kind.

What admission accepts, so that the CR and GitHub can agree. Each rule is there because GitHub would otherwise rewrite the
value (the CR would then differ from GitHub for ever) or refuse it (the controller would retry for ever). All measured
against GitHub on a throwaway repository, 2026-12-20:

| Rule on `names` | why |
|---|---|
| each item matches `^[a-z0-9][a-z0-9-]{0,49}$` | GitHub lowercases (`Beta-Upper` is stored as `beta-upper`); answers 422 for an underscore, for a leading hyphen and for more than 50 characters; a leading digit and exactly 50 characters are accepted |
| at most 20 items | GitHub answers 422 for 21; 20 are accepted |
| no duplicates (`uniqueItems`) | GitHub de-duplicates (`dup, dup, solo` is stored as `dup, solo`), so a duplicate would read as drift |
| at least one item (`minItems: 1`) | a repository with no topics answers 200 `{"names":[]}`, which this kind reads as absent. A CR that wants no topics is a deleted CR |

How it behaves:

- **The order of `names` does not matter.** GitHub chooses the order of the names it returns: it is not the order of the
  `PUT` and not always alphabetical (a set sent in two orders came back as `aardvark, kubernetes, kog-probe-aa1-unique,
  kog-probe-zq7-unique` both times, while `GET /repos` listed the same set alphabetically). The asset declares
  `names` with `uniqueItems: true` on scalar items, which oasgen reads from the update verb's body and compares as a set
  (oasgen-provider 1.14.0 and 1.17.0, `collectSetTypedArrayPaths`), and which the CRD carries as `x-kubernetes-list-type:
  set`. Without it the array would be compared position by position and the CR would `PUT` again at every resync
  ([oasgen-provider#617](https://github.com/krateo-platformops/oasgen-provider/issues/617)). `status.names` shows the
  order GitHub returned.
- **No identifiers.** The repository is the key and is in the path, like `AutomatedSecurityFixes`. Two CRs for one
  repository are a user error: each `PUT` replaces the other's set.
- **Absence is an empty list.** An existing repository with no topics answers `200 {"names":[]}`, never 404, so the `get`
  verb's `notFoundBody` is `(.names | length) == 0`. A repository that does not exist answers 404.
- **Delete clears every topic.** GitHub has no DELETE; deleting the CR sends `PUT {"names": []}`. To keep the topics on
  GitHub, annotate the CR `krateo.io/deletion-policy: orphan` before deleting it (see
  [Keeping a repository when its CR is deleted](#keeping-a-repository-when-its-cr-is-deleted)).
- **GitHub's own limits are the CR's limits.** The vendor description declares no pattern, no `minItems` and no `maxItems`;
  these are narrower on purpose and recorded in the asset. A topic GitHub would accept but this pattern refuses (none was
  found) would have to be set on GitHub.

The CI layer `topics` (`hack/oasgen-validate/topics`, a fake GitHub that returns the names in a different order from the
`PUT`) checks the single `PUT` at create, the absence of further `PUT`s over several resyncs, the restore after an
out-of-band removal, an update, the clearing `PUT` at delete, and the six admission refusals
([oasgen-validation](./oasgen-validation.md)).
property (which applies to every repository of the organization).

### Lookups — read only

For both kinds here, the values in `status` belong to the current `spec` only if `Ready=True` and `status.observedGeneration`
equals `metadata.generation`.

#### `OrgInfo` — look up an organization's numeric id

An `OrgInfo` CR reads `GET /orgs/{org}` and writes two fields into `status`: `id`, GitHub's numeric id of the organization, and
`login`, its name as GitHub writes it. `spec.org` is the name (not case sensitive). The kind has no create, update or delete
verb, so **nothing is ever written to GitHub**, and deleting the CR sends no request at all.

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: OrgInfo
metadata:
  name: org-info
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  org: your-organization
```

**This is general information and no proof of access.** GitHub answers this request for any organization, so a filled
`status.id` does not show that the token can do anything with that organization.

**Read `status.id` only while the CR is `Ready=True`.** The values stay in `status` after a later read that fails or finds
nothing:

| GitHub answers | The CR shows | `status.id` |
|---|---|---|
| 200 | `Ready=True` | the id GitHub returned at the last read |
| 404: no organization of that name (a user account is not one) | `Ready=False`, reason `CreateNotDeclared` ("the external API declares no create verb", which here means: not found) | not set for a name never found; otherwise the last value read |
| an error such as 500 | `Ready=Unknown`, reason `ObserveFailed` | the last value read |

**How fresh it is.** The controller reads at every resync, 3 minutes by default, and when the CR changes. So a change on
GitHub (for example a name that now belongs to another organization, with another id) reaches `status.id` within about 3
minutes. Each CR costs one request per resync, about 20 an hour, against the token's rate limit. The interval is the
`REST_CONTROLLER_RESYNC_INTERVAL` setting of the generated controllers, set on oasgen-provider for the whole cluster, not per CR.

It needs no more than the chart's floor, oasgen-provider 1.14.0. The CI layer `orginfo` (`hack/oasgen-validate/orginfo`, a
fake GitHub) checks the rows of the table, a changed id, and that no request but `GET` is ever sent
([oasgen-validation](./oasgen-validation.md)).

#### `OrgPropertyInfo` — list the custom properties an organization defines

An `OrgPropertyInfo` CR reads `GET /orgs/{org}/properties/schema` and writes into `status` how many custom properties the
organization defines (`count`) and their names (`names`, in GitHub's order). An organization with none gives `count: 0` and
`names: []`. Like `OrgInfo` it has one verb, `get`: nothing is written, and deleting the CR sends no request.

**Not installed by default.** It needs **oasgen-provider 1.25.0 or later**, above the chart's floor, so it is rendered only when
`kinds` names it, together with every other kind you use. An older oasgen-provider refuses its `RestDefinition`
(`pagination can only be set for 'findby' actions`) and the install fails. The reason: GitHub answers with a bare list, and the
controller reads one on a get only when the get declares `pagination`.

```yaml
apiVersion: github.krateo.io/v2022-11-28
kind: OrgPropertyInfo
metadata:
  name: org-properties
  namespace: krateo-system
spec:
  configurationRef:
    name: github-blueprints-config
  org: your-organization
```

The token needs the organization permission "Custom properties": read.

**Read `status` only while the CR is `Ready=True`.** The last values stay after a read that fails:

| GitHub answers | The CR shows | `count`, `names` |
|---|---|---|
| 200 | `Ready=True` | what GitHub returned at the last read |
| 403, the token may not read this | `Ready=False`, reason `AuthorizationDenied` | the last values read |
| 403 or 429, rate limit | not `Ready=True`; not `AuthorizationDenied` | the last values read |
| 404 | `Ready=False`, reason `CreateNotDeclared` (here: not found) | the last values read; not set if never read |
| an error such as 500 | `Ready=Unknown`, reason `ObserveFailed` | the last values read |

**No field says when the last read was.** The `Observed` condition stays `True` after a later read fails, so it does not mean
"read just now"; `Ready` does, as far as the last resync (3 minutes by default, longer while reads keep failing).

## Held Ready reasons (classified terminal)

`CorrelationTokenMissing`, `SpecChangeNoUpdateVerb`, `SpecChangeOutsideCompareScope` and `CreateRefusedPersistently` are
classified as terminal in plumbing's shared table of condition reasons (`conditions/terminal.go` in
krateo-platformops/plumbing). rest-dynamic-controller writes the reasons but does not act on the classification itself;
oasgen-provider 1.8.7 only aligned its docs with that table (krateo-platformops/oasgen-provider#1157). Two consumers act on it,
according to their source:
- The Helm 4 wait reader (`helm4/wait.go` in krateo-platformops/plumbing). For a CR in a `*.krateo.io` group (this chart's
  `github.krateo.io` qualifies) whose Ready is not True with a terminal reason, it reports kstatus `Failed`, so a Helm 4 wait
  that uses this reader stops waiting and reports the CR failed. Other `Ready=False` reasons read as in progress.
- The composition child-health rollup in composition-dynamic-controller
  (`go/composition-dynamic-controller/internal/composition/childhealth.go` in krateo-platformops/core-provider). A child at
  `Ready=False` with `CreateRefusedPersistently`, `SpecChangeNoUpdateVerb` or `SpecChangeOutsideCompareScope` is mapped to a
  failed child, so a Composition whose chart contains one of this chart's CRs in those states reports the child as failed
  instead of converging.

Which behaviour a cluster gets depends on the versions of those components, not on the oasgen-provider version.

Measured by this repo (kind, in-cluster fake vendor, 2026-12-06): `kubectl wait --for=condition=Ready --timeout=120s` on a CR
held in `SpecChangeNoUpdateVerb` (`DeployKey` and `RepoDeployment`) is unaffected. It ran to its 120 s timeout (exit 1) on
oasgen-provider 1.8.6 and 1.8.7. The Helm 4 wait reader and the composition rollup were not measured by this repo; the
descriptions above are from their source.

| Reason | What triggers it for this chart's kinds | How to clear it | Measured |
|---|---|---|---|
| `SpecChangeOutsideCompareScope` | Editing, after creation, a field the controller does not compare: `Issue` `issue_field_values`; `PullRequest` `sort`/`direction`; `Repository` `custom_properties` | Revert the edit (the CR returns to `Ready=True`) | `Issue` `issue_field_values`: yes (kind, 2026-12-06). `PullRequest` `sort`/`direction`: no, reported as `SpecChangeOutsideCompareScope` (measured on 1.8.2 only); `Repository` `custom_properties`: yes (kind, 1.11.0, 2026-12-07) |
| `SpecChangeNoUpdateVerb` | Editing a spec field of `DeployKey` or `RepoDeployment` that the controller does not compare | Revert the edit | yes, `DeployKey` `spec.title` and `RepoDeployment` `spec.description`, 1.8.6 and 1.8.7 (kind, 2026-12-06) |
| `CorrelationTokenMissing` | Not described here beyond the release's terminal semantics | Not measured | No |
| `CreateRefusedPersistently` | Every create of the CR answered with a refusal (a 400, 401, 404 or 422; for example a `DeployKey` create answered 422) for one hour, counted from the annotation `krateo.io/create-refused-since` that the controller writes at the first refused create (upstream's `DefaultCreateRefusalReportAfter`) | It clears when the vendor accepts the create, with no spec change; the CR returns to `Ready=True` (the annotation stays, see below) | yes, `DeployKey` and `PullRequest`, oasgen-provider 1.14.0 (GitHub CI, kind, fake vendor, 2026-12-09, run 48192874932): reported 3706 s after the annotation, cleared 20 s after the vendor accepted (see below) |

Measured by this repo (kind, in-cluster fake vendor, 2026-12-06), identical on oasgen-provider 1.8.6 and 1.8.7:
- `Issue` `issue_field_values` edited after creation reports `Ready=False`/`SpecChangeOutsideCompareScope`; nothing is
  sent to GitHub (no PATCH carrying the field over 420 s); after the edit is reverted, the CR returns to `Ready=True`
  within 400 s (1.8.7).
- `DeployKey` `spec.title` or `RepoDeployment` `spec.description` edited gives `Ready=False`/`SpecChangeNoUpdateVerb`
  within 1 s; it held for 300 s with nothing sent to GitHub; reverting the edit returned the CR to `Ready=True`.
- `kubectl wait --for=condition=Ready --timeout=120s` on a CR held in `SpecChangeNoUpdateVerb` ran to its 120 s timeout
  (exit 1) on both versions, for `DeployKey` and `RepoDeployment`.
- `CreateRefusedPersistently` measured on oasgen-provider 1.14.0 (GitHub CI, kind, in-cluster fake vendor, 2026-12-09, workflow
  run 48192874932, the `crp` layer of `oasgen-validate`, 11 of 11 expectations pass). The hour is anchored on the annotation
  `krateo.io/create-refused-since` (RFC3339, one-second resolution), not on Ready's `lastTransitionTime`. The annotation is
  written by the first refused create, once: its value equals the time of the first refused POST in the vendor's log to
  within the one-second rounding (0.4 s), and it never changed or disappeared in 378 samples taken every 10 s over the whole
  run, including after the vendor started accepting. A `DeployKey` whose every create was answered 422 reported
  `CreateRefusedPersistently` 3706 s after the annotation (never before 3600 s), after 129 refused create POSTs; the
  controller retries on every resync, so the report lands up to a resync after the hour. An observe error does not move the
  clock: a `PullRequest` refused the same way had its findby listing answered 500 for about 300 s from 1200 s after its
  annotation (13 listing 500s served; Ready went `Unknown`/`ObserveFailed`, 18 samples), the annotation stayed the same, and the
  report still arrived 3706 s after the annotation, not an hour after the `Unknown`. A `DeployKey` has no findby, so only a
  findby kind (`PullRequest`) can have an observe error. Clearing: once the fake accepted the create (201) the `DeployKey`
  was `Ready=True` after 20 s with `metadata.generation` unchanged (no spec change), and the controller wrote
  `krateo.io/external-create-succeeded` (3708 s after the annotation); `krateo.io/create-refused-since` remained, because
  nothing clears it, and a later success stamp makes it historical. A control `DeployKey` whose creates were accepted from
  the start never received the annotation and never reported the reason. The earlier 1.8.7 measurement (3721 s after Ready's
  `lastTransitionTime`, 130 attempts) was taken against the wrong clock and is superseded: the annotation shipped in
  oasgen-provider 0.96.0, so it applies to every supported version (>= 1.14.0). Caveat from upstream's source, not measured here:
  an unparsable annotation reads as "not yet", and a CR that was already `Ready=False` for another reason before its creates
  failed is still timed from the annotation, which starts at the first refused create.
- `CorrelationTokenMissing` was not measured.

Deleting and recreating the CR does not clear the state safely for these kinds:
- `Issue` has create/get/update only (no delete, no findby): deleting the CR leaves the GitHub issue, and recreating it opens a duplicate issue.
- `PullRequest` has create/findby/get/update (no delete): deleting the CR leaves the pull request open on GitHub, and a recreated CR re-adopts it through findby (open pull requests only), so recreating achieves nothing.
- `DeployKey` and `RepoDeployment` have create/get/delete: deleting the CR deletes the key or deployment on GitHub, and recreating it creates a new one with a new id.

In practice: a `kubectl wait --for=condition=Ready` on a CR in one of these states runs to its timeout. A Helm 4 wait using
Krateo's reader, and a Composition's child rollup, report the CR failed (per their source, not measured here).
Read the Ready reason to tell a held spec change from slow progress:

```console
$ kubectl get <kind> <name> -o jsonpath='{.status.conditions[?(@.type=="Ready")].reason}'
```

Revert the edit to clear `SpecChangeOutsideCompareScope` / `SpecChangeNoUpdateVerb`.

## Verify

```console
$ # oasgen should generate a CRD per kind, plus a <Kind>Configuration CRD for each
$ kubectl get crd | grep -c github.krateo.io     # 70 = 35 kinds + 35 Configurations
$ kubectl get restdefinitions.ogen.krateo.io -n krateo-system
$ # and a rest-dynamic-controller Deployment per kind it has reconciled
$ kubectl get deploy -n krateo-system \
    | grep -E 'repository|team|ruleset|environment|label'
```

Every Deployment that shows up there was generated by oasgen-provider, because the chart
ships none of its own: the release renders 35 ConfigMaps and 35 RestDefinitions and
nothing else.

Four RestDefinitions carry `SchemaWarnings` Warning events (and `status.schemaWarnings`) on
every generation, and that is expected. They come from GitHub's own description, not from a
fault in the install:

| RestDefinition | warnings | cause |
|---|---|---|
| `actionsvariableorg`, `actionsvariablerepo`, `environmentvariable` | 1 each | GitHub describes the create's `201` body as a bare `type: object` (an empty object), so the create response has no properties while the `get` response does |
| `repocontent` | 2 | `content` is an object in one response and a string in another |

Any other `SchemaWarnings` event is new and worth reading.

A CR can be `Ready=True` without being managed. If the controller has no identifier for it
(`status.id` or the kind's equivalent) and the kind declares no `findby` lookup, Observe
cannot reach GitHub at all and assumes the resource is up to date
(oasgen-provider#682). Only `Collaborator`, `PullRequest` and `UserRepository` declare
`findby`; the other 29 kinds can land here. Such a CR has no `Observed` condition, and its
`Ready` message starts with a fixed prefix, *"Resource is assumed to be up-to-date"*. A
related variant with the same prefix (*"… Returned body is nil."*) marks a CR whose read
returned `204`/`304`, so its spec was never compared. Either can be found across a cluster:

```console
$ kubectl get $(kubectl api-resources --api-group=github.krateo.io -o name \
      | grep -v configurations | paste -sd, -) -A -o json \
  | jq -r '.items[] | select(any(.status.conditions[]?;
      (.message // "") | startswith("Resource is assumed to be up-to-date")))
      | "\(.kind)/\(.metadata.namespace)/\(.metadata.name)"'
```

An empty result means no CR shows that message. From oasgen-provider 0.69.0 the message no
longer appears. Those releases report `Ready=False/NoIdentifierRecorded` for such a CR
instead and send the create again on every resync, about every 3 minutes. On 0.69.0 each
repeat overwrites the reason with `Creating` within about 2 seconds. On 0.70.0 the reason
stays. From 0.71.0 the create is sent once and the reason stays. The query above misses all
three. This check works on every version measured, 0.67.0 to 0.71.0: it lists CRs that were
created more than 10 minutes ago, whose create was recorded as successful, and which have
never been observed.

```console
$ kubectl get $(kubectl api-resources --api-group=github.krateo.io -o name \
      | grep -v configurations | paste -sd, -) -A -o json \
  | jq -r --argjson min 10 '.items[]
      | select((.metadata.annotations["krateo.io/external-create-succeeded"] // null) != null
          and (any(.status.conditions[]?; .type == "Observed") | not)
          and ((now - (.metadata.creationTimestamp | fromdateiso8601)) > ($min * 60)))
      | "\(.kind)/\(.metadata.namespace)/\(.metadata.name)"'
```

The 10-minute gate leaves out healthy new CRs, which have no `Observed` condition until
their first observe, about 2 minutes in. The age is the CR's own: each repeated create
re-stamps `external-create-succeeded`, so a check on that annotation's age never fires for
a CR stuck in the repeat. The previous version of this check had exactly that flaw.
Measured cause so far: a `DeploymentBranchPolicy` whose pattern already existed (see the
CI/CD caveats above).

### A CR stuck after an unknown create

A CR can also stop before it is ever created, and the check above does not list it, because
no create was ever recorded as successful. The controller found the CR's create still marked
pending (`krateo.io/external-create-pending` is newer than any succeeded or failed marker).
Before creating again it asks whether the object already exists. When it gets no answer, it
refuses rather than risk a second create. The `Ready` condition (`CreateOutcomeUnknown` from
oasgen-provider 0.76.0, `Creating` before it) and the `Synced` message carry a message that
starts with `cannot determine creation result`, and the controller sends the same message,
with the error appended, as a `CannotInitializeManagedResource` Warning event. On
oasgen-provider 1.0.0 that event does not arrive for a `findby` kind whose list matched
nothing: the message and its error come to 1044 characters, over the 1024 bytes the Kubernetes API
accepts for an event, and the API rejects it every time. From 1.1.0 the error is shorter and the
event arrives (979 bytes, measured on `PullRequest`)
([krateo-platformops/oasgen-provider#967](https://github.com/krateo-platformops/oasgen-provider/issues/967)).
Whether the event fits depends on the length of the error, so events with that reason can still
appear for other CRs whose error is shorter; seeing some does not mean this one arrived. Find
these CRs with the query below, not by their events. The advice in the message depends
on the version and the kind, and the reason the check could not answer follows it:

| oasgen-provider | what the message says to do |
|---|---|
| up to 0.82.0 | remove the `krateo.io/external-create-pending` annotation "if it is safe to proceed" |
| 0.83.0 and later | it clears by itself once the check answers; remove the annotation only if it never can, "after verifying whether the external resource exists". From 0.91.1: "only after verifying that the external resource does NOT exist", because removing it sends a create at once. On a `findby` kind whose object was never created the check never answers, so it does not clear by itself (see below) |
| 0.86.0 and later, on the 14 kinds listed below | "cannot determine creation result, and never will" (`Ready` reason `CreateOutcomeUnknown` up to 1.7.x, `CreateOutcomeUnanswerable` from 1.8.0, same message): verify by hand whether the resource exists "and then remove" the annotation, or delete the CR and keep the resource |

**Do not follow the last one as written.** It does not say what to do when the resource does
exist. Removing the annotation then sends a second create, which GitHub accepts for `Issue`,
`RepoDeployment` and a draft `Release`; the two recoveries are below.

On oasgen-provider 0.76.0 or later this is how a create whose outcome is unknown ends: a
5xx, a timeout, a dropped connection, a success the controller could not process, or a
refusal the controller does not read as "nothing was created". Which refusals it reads that
way depends on the version:

| oasgen-provider | a create refused with this is recorded as failed and sent again later | anything else stops here |
|---|---|---|
| 0.76.0 – 0.81.x | `400`, `422` | including `401` and `404` |
| 0.82.0 – 0.83.x | `400`, `401`, `422` (oasgen-provider#793) | including `404` |
| 0.84.0 and later | `400`, `401`, `404`, `422` (oasgen-provider#825) | `409`, 5xx, timeouts |

So before 0.84.0 a create against a repository that does not exist yet stops here even
though GitHub created nothing, and from 0.84.0 it is retried until the repository exists.

Measured on kind on 2026-11-18, released charts, no proxy. Two `Issue` CRs pointed at a
repository that did not exist yet, held for 4 minutes; then the repository was created.

| | 0.83.1 | 0.84.0 |
|---|---|---|
| while the repository is missing | `CreateOutcomeUnknown` within 5 s, 1 `POST` per CR, then none | `Ready=False/Creating`, `external-create-failed` stamped each time; 12 `POST`s per CR in 4 minutes |
| after the repository is created | still stuck after 12 minutes, 0 issues | both `Ready=True` about 1 minute later, exactly 1 issue per title |

On 0.84.0 each series is one `POST` and 5 retries, backing off 1, 2, 4, 8 and 16 s, so it
ends about 30 s after it starts. The next series starts on the controller's next resync,
`REST_CONTROLLER_RESYNC_INTERVAL`: 3 minutes by default, and the controller's startup line
read `resyncInterval` 3m with `maxErrorRetry` 5 and a 1 s minimum retry interval.
The series started 114 s and then 180.0 s apart. The first gap is shorter because the first
series started when the CRs were applied, not on a resync. So a CR whose repository never
appears sends 6 `POST`s every resync, indefinitely. That was measured on 2026-11-21 with 0.84.0: two
`Issue` CRs pointed at a repository that never existed, watched for 21 minutes. Each CR made exactly
6 refused attempts in each of 8 series: the one started when the CRs were applied, and 7 resyncs
180 s apart. Every series started its backoff again at about 1 s, with no taper. The retry limit
of 5 counts per queued event, and each resync queues a new one (oasgen-provider#846). `409` and 5xx stay out on every version: a `409` can mean the object already exists, and
after a 5xx GitHub may have created it and lost the answer. Before 0.76.0 such a create was
sent again instead (see the fourth duplicate-create route under
[Work tracking](#work-tracking--issues-releases-deployments)), and this state was reached
only through a rare race: azuredevops-provider-kog saw it in 1 of 15 forced races on 0.71.0.

To list the CRs in this state:

```console
$ kubectl get $(kubectl api-resources --api-group=github.krateo.io -o name \
      | grep -v configurations | paste -sd, -) -A -o json \
  | jq -r '.items[] | select(any(.status.conditions[]?;
      (.message // "") | startswith("cannot determine creation result")))
      | "\(.kind)/\(.metadata.namespace)/\(.metadata.name)"'
```

What happens next depends on how the kind is read:

- **Read by a `get` keyed on spec fields** (a `Label`, keyed on its name): the kind gets out
  of this state without help. If the object is found, the create is recorded as successful.
  If GitHub answers `404`, the runtime waits 2 minutes, clears the marker and creates.
- **Found through `findby`** (`Collaborator`, `PullRequest`, `UserRepository`; until the
  first observe, their identifiers are not on status, so a `get` cannot address them): if
  the list contains the object, the create is recorded as successful. A list in which
  nothing matches is **not** taken as absence, so these kinds never create again on their
  own. The outcome depends on the oasgen-provider version:
  - **up to 0.76.0, and from 0.78.0:** the CR stops at `CreateOutcomeUnknown`. The message
    starts as above and ends *"existence check: findby listed successfully but no item
    matched the resource's identifiers…"*. The Warning event meant for it is
    `CannotInitializeManagedResource`, which on 1.0.0 the Kubernetes API rejects as too long
    (see above). On a `PullRequest` measured in this state on 1.0.0 the only Warning event was the
    create's own `CannotCreateExternalResource`, once; on 1.1.0 the `CannotInitializeManagedResource`
    event arrives on each check. Recover it as below.
  - **0.77.0 only: the CR shows `Ready=False/Creating`**, and `Synced` says *"a create is
    pending: its outcome could not be determined on this pass and is checked again"*, with a
    `CreateOutcomePending` Warning event instead. It retries forever and asks for no action.
    If the object was never created, nothing will ever match, so the CR never moves on, and a
    parent composition counts it as still converging. This is a defect
    ([krateo-platformops/oasgen-provider#758](https://github.com/krateo-platformops/oasgen-provider/issues/758)),
    fixed in 0.78.0 (#759). Do not run these kinds on 0.77.0. On it, find these CRs with the
    second query below and recover them the same way. An event filter keyed on
    `CreateOutcomePending` finds nothing on any other version.

  Measured on kind on 2026-11-17 with `PullRequest`, on 0.77.0 and on 0.78.0, without
  a proxy. Two CRs were created against a repository that did not exist yet, so the create
  failed with `404` and stayed pending. (From 0.84.0 a `404` create is retried instead, so
  this way of reaching the state no longer works; a lost answer still reaches it.) The repository and both head branches were then
  created, with no pull request, so the list matched nothing. Over a 6-minute hold, 4
  minutes past the 2-minute grace, both versions sent no create and opened no pull
  request. 0.77.0 showed `Creating` throughout. 0.78.0 showed `CreateOutcomeUnknown` within
  12 s. Recovery was the same on both versions:
  - Pull request opened by hand for one CR: the CR found it on the next pass (94 s on both
    versions), recorded it as created and reported `Ready=True`, tracking that pull request.
  - Pending annotation removed on the other CR, after checking there was no pull request:
    the controller sent one create and opened exactly one pull request.

  `Collaborator` was measured the same way on both versions, but only up to the stuck state.
  Its `login` was the token's own account, so no invitation could reach anyone. The `PUT`
  against the missing repository failed with `404` and stayed pending. Once the repository
  existed, the `affiliation=direct` list matched nothing. Over a 6-minute hold neither
  version sent another `PUT`, and GitHub showed no direct collaborator and no invitation.
  0.77.0 showed `Creating`; 0.78.0 showed `CreateOutcomeUnknown` within 15 s. Neither
  recovery step was tried for `Collaborator`. `UserRepository` was not measured: its create
  (`POST /user/repos`) has no repository in the path to make fail, so the stuck state cannot
  be produced without a proxy. It takes the same path in the code.

  Measured again on kind on 2026-11-28 with `PullRequest` on oasgen-provider 1.0.0, this time
  with a create whose answer was lost, which is how this state is reached from 0.84.0. No
  proxy and no real GitHub: the chart's `githubBaseUrl` pointed at a fake GitHub API inside the
  cluster, whose pull-request list answered normally and which read each create and closed the
  connection without replying. Two CRs:
  - **The fake created nothing:** one create, then `CreateOutcomeUnknown` 16 s later, and the
    CR stayed there for the 32 minutes it was watched, 26 of them with the fake answering every
    request normally. Each resync listed the pull requests, matched nothing and sent no create.
    **`kubectl delete` did not complete:** after 300 s the CR was still there, with its
    finalizer and the pending annotation, so deleting the CR did not get it out of this state
    within 5 minutes (a longer wait was not measured).
    Its events were one `CannotCreateExternalResource` Warning (`Post ...: EOF`) and nothing
    describing the stuck state.
  - **The fake stored the pull request before dropping the answer:** the next existence check
    found it, the controller logged "Recovered from incomplete external create" and the CR was
    `Ready=True` 15 s after the create, with no second create. Deleting it took 0.3 s. So a
    `findby` kind does recover when the object exists; it is stuck only when the object was
    never created.

  The two CRs are the same kind with the same delete path (no delete verb), so the difference
  in deletion comes only from whether the existence check could find the object.

  From oasgen-provider 1.2.0 a RestDefinition can declare `spec.resource.absenceIsAuthoritative`.
  Its findby then treats "no match" as absent after a declared window, and this stuck delete
  completes. This chart does not declare it on `PullRequest`, `UserRepository` or `Collaborator`,
  because each lookup can miss an object that still exists: a `PullRequest`'s base can be changed,
  and a closed pull request leaves the open-only list (both measured); a repository can be renamed
  (measured); a `Collaborator` added from outside the organization is an invitation, which the list
  does not show. Declaring it would let the controller treat a live object as gone and create it
  again. On 1.2.0 and 1.3.0 the behaviour above is therefore unchanged; the measurements are in
  [the log](log.md).

  From oasgen-provider 1.4.0 the stuck CR says so instead of staying at `CreateOutcomeUnknown`.
  After 15 minutes without an answer, `Ready` changes to `CreateOutcomeUnresolved`, with one
  Warning event of the same reason. A CR deleted while stuck shows `DeletionWaitsOnCreateOutcome`
  at once, also with one Warning event. The delete still waits and the finalizer stays, because
  the resource may exist. (From oasgen-provider 1.8.0 this holds only for kinds that declare a
  delete verb; a kind without one is released at once, see
  [On oasgen-provider 1.8.0](#on-oasgen-provider-180).) The ways out are the ones above: verify by hand, then remove the
  `krateo.io/external-create-pending` annotation, or correct the identifier. The 15-minute bound
  is not a chart key; it can be set only through oasgen-provider's `rdc.env` map as
  `REST_CONTROLLER_CREATE_OUTCOME_UNRESOLVED_AFTER`, a Go duration such as `30m`. An unparseable
  value falls back to 15 minutes without a message. The controller's `Starting.` log line shows
  the configured value (0 when unset), and the escalation log line shows the bound in force.
  This applies only where the existence check can answer. For the 14 kinds in the next item the
  CR stays at `CreateOutcomeUnknown` with "and never will" and does not escalate (measured on
  1.4.0 with `Issue` and `Milestone`); from oasgen-provider 1.8.0 the reason is
  `CreateOutcomeUnanswerable` instead (see [On oasgen-provider 1.8.0](#on-oasgen-provider-180)). Before oasgen-provider 1.5.2 there was an exception while
  the controller cannot read the credential Secret: it reported `CreateOutcomeUnresolved`
  (measured on `Milestone` on 1.4.0, through a permissions race right after install, and on
  1.5.1 deliberately, with a credential that answers Forbidden), and on 1.4.0 it went back to
  `CreateOutcomeUnknown` on the first pass that read the Secret once the race resolved. From
  1.5.2 these kinds stay at `CreateOutcomeUnknown` with "and never will" even when the
  credential cannot be read (measured 2026-11-30).
  Measured on kind on 1.4.0 (2026-11-30) with `PullRequest` and the same fake GitHub API as on
  2026-11-28; the measurements are in [the log](log.md).
- **Server-assigned identifier and no `findby`:** until the identifier is on status, the
  question has no answer, so the CR waits indefinitely at `CreateOutcomeUnknown` (from
  oasgen-provider 1.8.0, at `CreateOutcomeUnanswerable`).
  [configuration](configuration.md) lists those kinds under *Server-assigned identifiers*;
  `Issue`, `RepoDeployment` and a draft `Release` are the ones where a second create would
  be a duplicate.

  From oasgen-provider 0.86.0 each RestDefinition says in advance which group it is in, with
  an `ExistenceAnswerable` condition. On this chart it is `False` on these 14 kinds, measured
  on kind on 0.87.0 through 0.90.0 (2026-11-22), on 0.91.1 (2026-11-23), on 0.92.0 (2026-11-24), on 0.93.0 to 0.97.0 (2026-11-25), on 0.98.0, 0.99.0 and 1.0.0 (2026-11-28), and on 1.1.0, 1.2.0 and 1.3.0 (2026-11-29), and on 1.4.0 (2026-11-30); `True` on the other 18:

  | kind | GET parameter | mapped from | correct? |
  |---|---|---|---|
  | `Autolink`, `CodeSecurityConfig`, `DeployKey`, `DeploymentBranchPolicy`, `OrgRuleset`, `OrgWebhook`, `Release`, `RepoDeployment`, `RepoRuleset`, `RepoWebhook`, `RunnerGroup` | the kind's `*_id` | `status.id` | yes: GitHub assigns the id |
  | `Issue`, `Milestone` | `issue_number` / `milestone_number` | `status.number` | yes: GitHub assigns the number |
  | `Team` | `team_slug` | `status.slug` | yes: GitHub derives the slug, and it is not a spec field |

  **On 0.86.0 only, `Repository` is wrongly shown as `False` too.** It reads its GET path from
  `status.name` (the name GitHub actually assigned, see [configuration](configuration.md)), but
  before the first create that field is absent and the mapping is skipped, so the path is filled
  from `spec.name` and the existence check can read the repository. The 0.86.0 controller
  behaves that way; only the condition was wrong. 0.87.0 fixed the condition
  (oasgen-provider#880), and the 0.87.0 install shows `Repository` as `True`.

The second query, for 0.77.0 only. A CR with a create in flight shows this message briefly,
so look at the ones that keep it across several resyncs:

```console
$ kubectl get $(kubectl api-resources --api-group=github.krateo.io -o name \
      | grep -v configurations | paste -sd, -) -A -o json \
  | jq -r '.items[] | select(any(.status.conditions[]?;
      (.message // "") | startswith("a create is pending")))
      | "\(.kind)/\(.metadata.namespace)/\(.metadata.name)"'
```

**To recover one, look on GitHub first, then do one of two things.** Both were measured on
kind on 2026-11-16 with oasgen-provider 0.76.0, on two stuck `Issue` CRs, after creating
on GitHub an issue matching each CR:

- **GitHub has the object: write its identifier to the CR's status.** For an `Issue` that
  is the issue number:

  ```console
  $ kubectl patch issues.github.krateo.io <name> -n <namespace> \
      --subresource=status --type=merge -p '{"status":{"number":42}}'
  ```

  Leave the annotations alone. The controller reads the issue on its next pass (76 s in the
  measurement), records the create as successful (`external-create-succeeded` joins
  `external-create-pending`) and reports `Ready=True`, tracking that issue. No create is
  sent. `--subresource=status` is required: without it `kubectl` reports `patched` and the
  apiserver drops the status change.

  **The patch does not start a pass of its own.** The CR keeps showing
  `CreateOutcomeUnknown` until the next periodic one, up to
  `REST_CONTROLLER_RESYNC_INTERVAL` (default 180 s). Wait that long before judging the
  result. Above all, do not fall back to removing the annotation because the CR still looks
  stuck: the object exists at that point, so the controller would create a second one.

  The GitHub measurement reached this state through a `404`, which stands in for a lost
  answer (on 0.84.0 and later a `404` no longer leads here). Another oasgen-generated provider (azuredevops-provider-kog) measured the real
  thing on 0.76.0: its create landed on the vendor, but the controller timed out before the
  answer arrived. The CR stopped at `CreateOutcomeUnknown` with only the pending annotation.
  Writing the identifier the same way, leaving the annotations alone, brought it to
  `Ready=True` on the next resync, about 3 minutes later. The vendor held one object
  throughout. That is one triggered trial in eight.
- **GitHub has no such object: remove the pending annotation.**

  ```console
  $ kubectl annotate issues.github.krateo.io <name> -n <namespace> \
      krateo.io/external-create-pending-
  ```

  The controller sends the create at once. **Do this only after checking GitHub**, because
  it creates whether or not the object exists. In the measurement the issue already existed
  and the CR was re-created anyway: GitHub then held two issues with that title, the CR
  tracked the new one (`#3`), and the first (`#2`) was tracked by nothing. That is the
  advice in the message, followed without checking first.

**Deleting the CR instead depends on the version and the kind.** (From oasgen-provider 1.8.0 a
kind that declares no delete verb is released first, whatever the create outcome; see
[On oasgen-provider 1.8.0](#on-oasgen-provider-180).) For the 14 kinds above, from
0.86.0 the CR goes away and **anything the create made on GitHub stays there**, also for a kind
whose CR normally deletes it. The controller records an
`ExternalResourceKeptExistenceUnanswerable` Warning event and calls nothing. To delete the object
too, write its identifier to the CR's status first, wait for `Ready=True`, then delete the CR.
Adopting it that way is the measurement above, on 0.76.0; the delete that follows was not
measured.

Measured on kind on 2026-11-24, with no access to GitHub: three CRs carrying the pending
annotation and the controller's finalizer, then deleted. The annotation was set by hand, so no
create had been sent.

| | 0.85.2 | 0.91.1 |
|---|---|---|
| `Issue` (no delete verb) | still there after 5 minutes | gone within 60 s |
| `Milestone` (has a delete verb) | still there after 5 minutes | gone within 60 s, no request sent |
| `Label` (control: read by name, GitHub unreachable) | still there after 5 minutes | still there after 5 minutes |

The `Label` row is intended: its existence can be read once GitHub answers, so deletion waits.
The branch was added in 0.86.0 and has been measured on 0.91.1 and on 1.4.0 (2026-11-30):
`Issue` and `Milestone` were released within 10 s with the event, and `Label` was still waiting
after 5 minutes, now showing `DeletionWaitsOnCreateOutcome`. A delete while the controller cannot
read the credential Secret, on `Milestone`: below 1.5.2 (measured on 1.5.1) it waits with
`DeletionWaitsOnCreateOutcome` and keeps the finalizer (still present after 300 s); from 1.5.2
it is released within 10 s with the event, as for a readable credential.

To trace what a kind's controller does against GitHub, set the opt-in
`krateo.io/connector-verbose: "true"` annotation on a single CR and read that kind's own
controller's logs. There is one log to check per kind and no second place to look: with all
35 kinds native, nothing sits in front of them. The annotation works only on the CR being
reconciled: the controller reads it from that object, so setting it on a RestDefinition does
nothing (oasgen-provider#552).

> **Treat verbose as a temporary debug aid only — never leave it on by default, and never set
> it on a CR that carries a secret.** With the annotation on, rest-dynamic-controller dumps
> every request *including the body*, and every response, to the pod log
> (`httputil.DumpRequestOut(req, true)` at
> `go/rest-dynamic-controller/internal/tools/client/restclient.go:1316`, oasgen-provider tag
> 0.56.0). Redaction is narrow by design: it covers only values the provider resolved through a
> `secretRef` (`RedactValues`, :1310-1320, :1407) and nine credential *header* names, among them
> `Authorization`, so the bearer token is not written to the log (`credentialHeaders` and
> `credentialHeaderRe`, :1455-1479). There is deliberately no pattern-based redaction of the
> body (:122). This chart resolves nothing through `secretRef`, so every value a spec sends in
> the request body is written to the log in cleartext. That includes a
> `RepoWebhook`/`OrgWebhook` `spec.config.secret` (the HMAC key, sent on create and update),
> `RepoContent` file content, and anything else in the spec. Pod logs are usually readable far
> more widely than the CR itself (for example through log aggregation), so enable verbose only
> briefly, on a non-sensitive CR, and leave it off entirely on any webhook CR. The samples under
> `chart/samples/` no longer set it.

### On oasgen-provider 1.8.0

Measured on kind with oasgen-provider 1.8.0-rc.2, which has the same code as 1.8.0 (2026-12-01).
Everything above is unchanged on older versions; this is what differs from 1.8.0.

- **`Ready` reason `CreateOutcomeUnanswerable`.** A create was started
  (`krateo.io/external-create-pending` is set) and the kind's existence check can never answer:
  the read needs a server-assigned id that was never recorded, and the kind has no lookup. Here
  that is `Issue` and `Milestone`. `Ready` is then `False/CreateOutcomeUnanswerable`. Before 1.8.0
  the same state read `False/CreateOutcomeUnknown` with a message containing "and never will"; the
  message text is unchanged. It never escalates to `CreateOutcomeUnresolved` and needs a person:
  verify on GitHub that the resource does not exist and remove the annotation, or delete the CR.
  `CreateOutcomeUnknown` now means only the answerable, re-checked state (kinds with a lookup, for
  example `Label` and `PullRequest`). That state still escalates to `CreateOutcomeUnresolved`
  after the bound (15 minutes), and on delete to `DeletionWaitsOnCreateOutcome` for kinds that
  declare a delete verb.
- **Kinds with no delete verb are released at once.** Deleting the CR releases the finalizer
  immediately, with one Warning event, reason `DeleteNotDeclared`: "the external API declares no
  delete verb, so the external resource is kept (as for deletion-policy=orphan) and the finalizer
  is released". The GitHub object is kept. This happens before any create-outcome wait, so on
  1.8.0 a stuck `PullRequest` or `Issue` CR is deleted at once; on oasgen-provider below 1.8.0 it
  was held at `DeletionWaitsOnCreateOutcome` (measured on 1.7.0). In this chart the kinds with no
  delete verb are `PullRequest` and `Issue` (read from `chart/templates/rd-*.yaml`: the only two
  RestDefinitions of 32 with no `action: delete`). For a no-delete kind with an unknown create
  outcome, re-applying the CR is safe where there is a `findby`: for `PullRequest` the lookup
  runs before any create, so an existing pull request is adopted, not duplicated. `Issue` has no
  `findby`, so re-applying it can create a duplicate: verify by hand first, as above.
- **Kinds with no update verb report drift and never correct it.** In this chart: `Autolink`,
  `AutomatedSecurityFixes`, `DeployKey`, `RepoDeployment` and `Workflow` (the five RestDefinitions
  with no `action: update`). When the spec differs from GitHub, `Ready` is
  `True/UpdateNotDeclared`: drift is reported, no update request is ever sent, and there is no
  `DriftNotConverging`. Editing the spec does not change GitHub; recreate the object instead. On
  oasgen-provider below 1.8.0 such a CR could show `Ready=False/DriftNotConverging` after
  about 11 minutes (the fifth check; measured 653 s on oasgen 1.7.0).

Known issues in 1.8.0:

- [oasgen-provider#1052](https://github.com/krateo-platformops/oasgen-provider/issues/1052)
  (fixed in 1.8.1, see [On oasgen-provider 1.8.1](#on-oasgen-provider-181)): the
  drift latch can stop issuing updates after 2 attempts in about 5 minutes instead of 4 in about
  11 (measured on 1.8.0-rc.2 and 1.7.0). A vendor that drops writes while settling can be left at `DriftNotConverging` until the
  spec is edited; a vendor that settles by itself recovers. Fixed in 1.8.1.
- [oasgen-provider#1053](https://github.com/krateo-platformops/oasgen-provider/issues/1053)
  (fixed in 1.8.1, see [On oasgen-provider 1.8.1](#on-oasgen-provider-181)): a CR
  latched at `DriftNotConverging` emits a "not updating ..." Warning event on every check (about
  every 3 minutes) for as long as it stays latched.
- [oasgen-provider#1058](https://github.com/krateo-platformops/oasgen-provider/issues/1058): the
  `CannotInitializeManagedResource` event message can be truncated at 1024 bytes, cutting its
  last part.

### On oasgen-provider 1.8.1

Measured on kind against oasgen-provider 1.8.1 (2026-12-01), and compared with the same tests on
1.8.0. Everything above is unchanged on older versions; this is what differs from 1.8.1.

- **The drift latch is restored.** A resource whose GitHub value keeps differing from the spec gets
  4 update attempts before `Ready=False/DriftNotConverging`, which latches about 11 minutes after
  creation (measured 658 s; 653 s on 1.7.0). On 1.8.0 it latched after 2 attempts in about
  5 minutes, which could leave a resource stuck when GitHub accepts a write but applies it only
  later. On 1.8.1 a later attempt goes through and the resource becomes `Available`
  ([oasgen-provider#1052](https://github.com/krateo-platformops/oasgen-provider/issues/1052)).
- **One latch warning.** When the latch engages, the controller emits exactly one Warning event,
  reason `DriftNotConverging`: "not updating <name> again: field <f> has differed for 5
  consecutive checks and the update does not resolve it". On 1.8.0 and earlier it emitted a
  Warning with reason `ResourceUpdated` on every check for as long as the CR stayed latched. The
  `Ready` condition still updates on every check and carries the running count
  ([oasgen-provider#1053](https://github.com/krateo-platformops/oasgen-provider/issues/1053)).
- **New `Ready=False` reason `SpecChangeNoUpdateVerb`.** Editing a spec field of a kind that has
  no update verb, when the field is not part of what the controller compares (`compareScope:
  identifiersAndStatus`), now reports `Ready=False/SpecChangeNoUpdateVerb` naming the field, for
  example "spec.title changed at generation 2 but this kind declares no update verb; ...". Nothing
  is sent to GitHub, and `status.observedGeneration` stays at the previous generation: it does not
  claim the edit was applied. In this chart that is `DeployKey` and `RepoDeployment` (read from
  `chart/templates/rd-deploykey.yaml` and `rd-repodeployment.yaml`: no `action: update`,
  `compareScope: identifiersAndStatus`). On 1.8.0 the same edit was silently dropped: `Ready`
  stayed `True/Available` and `observedGeneration` advanced to the new generation. To apply the
  change, revert the spec, or delete the CR and create it again with the new value (a deploy key is
  immutable on GitHub).
- **Not reported for the other no-update kinds.** `Autolink` (`compareScope: fullSpec`, set
  explicitly), `AutomatedSecurityFixes` and `Workflow` (`compareScope` not set, so the default
  `fullSpec`) have no update verb either, but on 1.8.1 a spec edit on them is not reported as
  `SpecChangeNoUpdateVerb`. If GitHub returns the field, the difference shows as drift
  (`Ready=True/UpdateNotDeclared`, as in 1.8.0). Known upstream gap
  ([oasgen-provider#1064](https://github.com/krateo-platformops/oasgen-provider/issues/1064)).
- **Stuck-create message for kinds with no delete verb.** For `PullRequest` and `Issue`, the message
  now reads "cannot determine creation result; reconciliation waits for it (deleting this object
  releases it immediately and keeps the external resource, because its management policy or API
  declares no delete)...". On 1.8.0 it said "reconciliation and deletion both wait for it", which
  was wrong for those kinds. Behaviour is unchanged (delete is released at once with
  `DeleteNotDeclared`); only the wording is corrected (runtime v1.43.1).

Known issues in 1.8.1:

- [oasgen-provider#1058](https://github.com/krateo-platformops/oasgen-provider/issues/1058): the
  `CannotInitializeManagedResource` event message can be truncated at 1024 bytes.
- [oasgen-provider#1064](https://github.com/krateo-platformops/oasgen-provider/issues/1064)
  (fixed in 1.8.2, see [On oasgen-provider 1.8.2](#on-oasgen-provider-182)): a spec
  edit on `Autolink`, `AutomatedSecurityFixes` and `Workflow` is not reported as
  `SpecChangeNoUpdateVerb` (see above).
- [oasgen-provider#1066](https://github.com/krateo-platformops/oasgen-provider/issues/1066)
  (fixed in 1.8.2, see [On oasgen-provider 1.8.2](#on-oasgen-provider-182)): each
  successful update emits two Normal events, `UpdatedExternalResource` ("Successfully requested
  update of external resource") and `ResourceUpdated` ("Updated external resource: <name>"). Count
  one of them, not both.

### On oasgen-provider 1.8.2

Measured on kind against oasgen-provider 1.8.2 (2026-12-02), and compared with the same tests on
1.8.1. This section lists only what differs on 1.8.2; everything above still applies.

- **One event per update.** A successful update now emits one Normal event, `UpdatedExternalResource`
  ("Successfully requested update of external resource"). The second Normal event, `ResourceUpdated`
  ("Updated external resource: <name>"), is gone: measured one event per update. Anything that counts
  Normal update events no longer double-counts. `ResourceUpdated` now appears only as a Warning, for
  update failures
  ([oasgen-provider#1066](https://github.com/krateo-platformops/oasgen-provider/issues/1066)).
- **Unreturned spec edits are reported, with no visible change here.** For kinds compared with
  `fullSpec` (the default), an edited spec field that the vendor's GET response never returns is now
  reported instead of being treated as compared
  ([oasgen-provider#1064](https://github.com/krateo-platformops/oasgen-provider/issues/1064)). In this
  chart nothing changes: `Autolink`'s GET returns every spec field, and the spec fields of
  `AutomatedSecurityFixes` and `Workflow` are all request-path parameters. So
  `SpecChangeNoUpdateVerb` still applies only to `DeployKey` and `RepoDeployment`, as on 1.8.1.
- **An edit made while the kind's controller is not running is sent later.** For example during a
  rollout, an edit is not reported and not recorded as applied; the next successful update of that
  resource sends it. Measured: an edit to a `RepoContent`'s `message` made while its controller was
  scaled down produced no request, no event and no status change; a later edit to `content` sent one
  PUT carrying both changes. Nothing to do unless something goes wrong.

Known issues in 1.8.2:

- [oasgen-provider#1058](https://github.com/krateo-platformops/oasgen-provider/issues/1058): the
  `CannotInitializeManagedResource` event message can be truncated at 1024 bytes.
- Bare singular names with `kubectl`: oasgen releases up to and including 1.8.2 tag each kind and its
  `<Kind>Configuration` with the same category, so `kubectl get <kind> <name>` fails with
  `error: you must specify only one resource`. Use the qualified plural; see the note
  "Why the examples use qualified resource names" near the top of this page. A future oasgen change
  ([oasgen-provider#1084](https://github.com/krateo-platformops/oasgen-provider/issues/1084),
  unreleased) drops that category.

### A create that succeeded but whose status write was lost

oasgen-provider 1.10.0 added a generation warning, `ObserveAddressedByCreatePopulatedStatus`. It fires for a kind when every `get` and `findby` route is addressed by a status field that only the create response fills in. The risk it names: the create reaches GitHub, the status write fails, and the next observe cannot build its request, so the object at GitHub is not tracked by any CR. Rendering this chart on 1.10.0 raises it for 15 kinds (measured 2026-12-07: the CRDs are identical to 1.9.0, 64 of 64; findings went from 7 to 22, all 15 new ones of this code). It is a render-time warning, not a runtime failure, and no CRD changes ([#194](https://github.com/krateo-blueprints/github-provider-kog/issues/194)).

This is not the window of [A CR stuck after an unknown create](#a-cr-stuck-after-an-unknown-create). There the create got no answer and the CR stops at `CreateOutcomeUnknown`. Here the create was answered with success and only the status write after it was lost, so recovery enters create again, and the symptom is on GitHub, not on the CR: either a second object or a refused create. oasgen-provider traced this in source and has not seen it live; the per-kind outcomes below come from what GitHub does with a repeated create, measured as dated.

| kind | outcome after a lost status write | why | status / plan |
|---|---|---|---|
| `Repository` | none in the normal case; a loop only if GitHub normalised the name | the get maps `name` from `status.name`, but the runtime falls back to `spec.name` when it is absent. A normalised name is refused with 422 (names are unique) | false positive, fixed upstream in oasgen-provider 1.11.0 ([#1198](https://github.com/krateo-platformops/oasgen-provider/issues/1198)); the warning goes away there |
| `Autolink` | create refused, CR does not become ready, the autolink stays at GitHub untracked (a loop, not a duplicate) | `key_prefix` is unique per repository (identical POST refused, measured 2026-11-14) | not planned: a lookup by this key needs a match key that is separate from `identifiers`, which oasgen-provider does not have (see below) |
| `RepoRuleset` | same loop | `name` is unique ("Name must be unique", measured 2026-11-14) | not planned: a lookup by this key needs a match key that is separate from `identifiers`, which oasgen-provider does not have (see below) |
| `Milestone` | same loop | `title` is unique per repository (measured 2026-11-14). A **closed** milestone also blocks the title: 422 `already_exists`, measured 2026-12-07 | not planned: a lookup by this key needs a match key that is separate from `identifiers`, which oasgen-provider does not have (see below) |
| `DeploymentBranchPolicy` | no duplicate and no loop: GitHub returns the existing policy | a branch and a tag policy can share a name, so `name` alone is not unique, but name plus type is: a repeated create returned the existing policy, and the list still showed 2 (measured 2026-12-07 on a throwaway repository) | no lookup, by owner decision. The warning stays on this kind as a known false alarm |
| `CodeSecurityConfig` | create refused, config stays at GitHub untracked (a loop, not a duplicate) | names are unique per organization, so a repeated create is refused | not planned: GitHub's list paginates only by `Link`-header cursors, which oasgen-provider cannot follow ([#1200](https://github.com/krateo-platformops/oasgen-provider/issues/1200)). A first-page-only lookup was rejected on purpose: it would silence the warning and still lose configs past the first 100 |
| `Issue`, `RepoDeployment`, `Release` (draft) | **a duplicate at GitHub**; the CR tracks one object and the other is tracked by nothing | GitHub accepts an identical second create (measured 2026-11-14: 2 objects each; a published `Release` is refused by `tag_name`) | none possible: there is no unique key to look up. See [Work tracking](#work-tracking--issues-releases-deployments) |
| `RepoWebhook` | a repeat of an identical body is refused (a loop); a second hook is possible only when the body differs | identical `RepoWebhook` POST refused, 1 object (measured 2026-11-14). `url` alone is not unique | none planned |
| `OrgWebhook` | not measured; expected to follow `RepoWebhook`, but the org-level create was not tested | org-level writes were not measured on 2026-11-14 | none planned |
| `DeployKey`, `OrgRuleset`, `RunnerGroup`, `Team` | **unknown**: whether GitHub refuses or duplicates a repeated create has not been measured for these | `DeployKey`: deploy keys are disabled in the test organization. `OrgRuleset`, `RunnerGroup`, `Team`: org-level creates were not measured. A `Team` slug is derived by GitHub and is not a spec field | undecided; do not assume either outcome |

Notes:

- **What an operator sees.** On a loop kind the CR is not ready, each resync sends a create that GitHub refuses (4xx), and the object already exists at GitHub with no CR status pointing at it. (This is inferred from GitHub refusing a repeated create, measured as dated in the table; the lost-status-write window itself has not been reproduced.) On a duplicate kind the CR reports `Ready=True` and nothing mentions the extra object. Compare the objects at GitHub with your CRs, as the guidance under [Work tracking](#work-tracking--issues-releases-deployments) says for duplicates created on older releases. Upgrading does not remove a duplicate that already exists.
- **Cleaning up a duplicate.** Delete the surplus object at GitHub by hand, keeping the one the CR tracks (its identifier is on `status`). If you cannot tell which one the CR tracks, compare `status.number` or `status.id` with the objects. For a CR that is stuck rather than duplicated, use [A CR stuck after an unknown create](#a-cr-stuck-after-an-unknown-create), where, if GitHub has the object, you "write its identifier to the CR's status" (measured on `Issue`, 0.76.0).
- **Why there is no lookup for `Autolink`, `RepoRuleset` and `Milestone`.** A `findby` matches only on the RestDefinition's `identifiers`, and those are immutable on a deployed cluster, so switching them to a spec key would be refused by `helm upgrade`. A separate match key per verb would avoid that. It is requested in oasgen-provider ([#1201](https://github.com/krateo-platformops/oasgen-provider/issues/1201)), is not in any release up to 1.21.0, and is not scheduled (checked 2026-12-24). These kinds behave as the table says: a refused create that repeats, never a duplicate. To recover, write the identifier of the existing object to the CR's status (measured on `Issue`; see [A CR stuck after an unknown create](#a-cr-stuck-after-an-unknown-create)).
- **Rule kept.** There is no `findby` on a key GitHub does not keep unique, because a wrong match would adopt someone else's object.

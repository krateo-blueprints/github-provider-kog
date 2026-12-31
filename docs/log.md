---
type: Log
title: github-provider-kog — log
description: Curated chronological history of github-provider-kog — notable changes and decisions, not a generated changelog.
resource: oci://ghcr.io/krateo-blueprints/charts/github-provider-kog
tags: [log, history]
timestamp: 2026-09-15T00:00:00Z
---

# Log

Curated history; release notes live in GitHub Releases.

## 2026-12-29 — text fields are checked and quoted (0.29.1)

`resourceGroup`, `configurationName`, `secretName` and `secretKey` have a pattern in `values.schema.json`, and the templates of both charts
quote them. A name that Kubernetes accepts works as before; any other is refused when the chart is rendered. The objects are the same.

## 2026-12-27 — what an update of an existing repository sends

The configuration page said that `default_branch` is never sent. It is: an update carries the value just read, so it changes nothing.
The usage guide now says so, and that visibility stays as it is. Measured on oasgen-provider 1.22.0. No change to what the chart renders.

## 2026-12-26 — `OrgInfo`, a read-only lookup (0.29.0)

New kind `OrgInfo`: it reads `GET /orgs/{org}` and writes the organization's numeric id and name into `status`. It has no
create, update or delete verb. No floor change. The CI layer `orginfo` checks its behaviour against a fake GitHub.

Also new, and rendered only when `kinds` names it: `OrgPropertyInfo`, which reads how many custom properties an organization
defines and their names. It needs oasgen-provider 1.25.0 or later (the first that reads a bare list on a get). CI layer
`orgpropertyinfo`.

## 2026-12-26 — a repository that already exists

The usage guide says that a `Repository` CR takes over a repository of the same name, that deleting the CR then deletes it, and how to
look first with `observe`. Measured on oasgen-provider 1.24.0. No change to what the chart renders.

## 2026-12-26 — a repository the token can no longer see

The usage guide describes what happens when GitHub answers `404` for a repository that still exists: a second repository can be created
under the old name. It names the annotation that prevents it. Measured on oasgen-provider 1.18.0 and 1.24.0. No change to what the chart renders.

## 2026-12-26 — what stays after removal, with oasgen-provider 1.22.0

The README names three more things that stay: one `...-controller-digest-key` Secret per kind (new with oasgen-provider 1.22.0), one
Lease per kind, and one Lease per installed package and version. The usage guide says to remove a refused second copy before an update to oasgen-provider 1.23.0. No change to what the
chart renders.

## 2026-12-25 — one installation per kind and cluster (0.28.0)

The main chart refuses to render when another live installation already owns one of the kinds it is asked to install, so a second
copy creates nothing. Found by installing a second copy of 0.27.2 through Krateo: oasgen-provider refuses it kind by kind, the
refused RestDefinitions stay, and deleting them damages the first copy (oasgen-provider#1380, the controller takes the first
RestDefinition of its kind by namespace and name). New value `checkExistingInstallation` (default `true`), new template
`chart/templates/once.yaml`, a table of the 34 CRD plurals in `_helpers.tpl` (two irregular: `actionsvariablerepoes`, `teamrepoes`),
`hack/assert-one-copy.py` and a lint job. Taken from azuredevops-provider-kog 0.34.x, with these differences: the table is built from
the CRDs of a real cluster and checked in CI against oasgen-render; the refusal sentence names this chart; the config chart needs no check.
The usage guide says how to remove an existing refused second copy, measured before and after the damage.

## 2026-12-25 — both packages carry a README

`chart/README.md` and `config-chart/README.md` are new, so each published package says what it does, what must exist first,
how to install and remove both packages through Krateo, and what stays afterwards. The list of what stays was measured: whole
cluster before and after, all 34 kinds, core-provider 2.13.193, oasgen-provider 1.21.0. The `<Kind>Configuration`
definitions and the version-label rule stay (oasgen-provider#1375). `docs/api.md` now names the composition kind the
cluster serves, `GithubProviderKog`, and all three values. No change to what the charts render.

Two faults found by the same tests, both in oasgen-provider and both documented here until they are fixed:

- a `RepoContent` can't be deleted on GitHub, because no release up to 1.22.0 sends the body a DELETE declares
  (oasgen-provider#1377). `docs/design-repocontent.md` claimed the opposite and is corrected.
- deleting the package while a GitHub resource still exists leaves that resource undeletable until its OpenAPI ConfigMap is
  given back (oasgen-provider#1378). It starts 5 minutes after the deletion, when core-provider stops waiting for the resource
  and uninstalls the rest. The README of 0.27.1 said to create the composition again. That is not dependable: the
  controller takes the first RestDefinition of its kind by name, so it works only when the new random suffix sorts before
  the old one. From 0.27.2 the README gives the commands for the ConfigMap.

## 2026-12-24 — docs: no lookup planned for a lost status write

`Autolink`, `RepoRuleset`, `Milestone` and `CodeSecurityConfig` keep their behaviour after a create
whose status write was lost: GitHub refuses the repeated create, so the CR loops and no duplicate
appears. The lookups planned on 2026-12-07 are dropped (drafts #195 to #197 closed, #194 closed).
They need match keys separate from `identifiers` (oasgen-provider#1201) or a cursor read from the
`Link` header (oasgen-provider#1200). Neither is in any release up to 1.21.0, and neither is
scheduled. The usage guide says so, and no longer names 1.12.0.

## 2026-12-22 — Docs: what a refused custom property value looks like

`docs/usage.md` said a `RepoCustomPropertyValue` that GitHub refuses is not Ready until its spec is fixed. That holds only for a
new CR. When a working CR is changed to a refused value, `Ready` stays `True` and only `Synced` turns `False`; GitHub's own sentence
is in the controller's log, never on the CR. Found in an end-to-end rehearsal with a composition, chart 0.26.0 and oasgen-provider 1.18.0.
No change to `chart/`.

## Unreleased — `RepoCustomPropertyValue` refuses names and values GitHub cannot store

GitHub's documentation ("Managing custom properties for repositories in your organization") limits a property name to letters,
digits and `_ - $ #` (no spaces), at most 75 characters, and a value to at most 75 printable ASCII characters other than the
double quote. GitHub's OpenAPI description declares none of it, so a CR that broke a limit was admitted and then stayed at
`Ready=False` with a 422. The asset now carries `pattern` and `maxLength` on `property_name`, `value` and each item of
`values`, as `RepoTopics` does for `names`; `hack/cel-rule-examples.yaml` gains 15 accepted and refused examples (75 and 76
characters, a space, `acme.io/team`, an accented letter, a double quote, `$` and `#`) that the `--admit` job runs against a
real API server. An empty `value` stays admitted: nothing settles whether GitHub stores one. Name matching stays
case-insensitive. **`CustomProperty` is unchanged**: its `property_name` is a path parameter only, and a constraint on a path
parameter does not reach the CRD (measured on GitRef, oasgen-provider 0.38.0: `spec.ref` is built from the body schema), so
a limit there would be documentation only; its `allowed_values` and `default_value` carry no documented limit in this
repository. The pattern and length keywords are not compared by `assert-oas-adherence.py`, so there is no exceptions entry (as
for `RepoTopics`). Also: a comment in `repository.yaml` named a cluster; it now describes it by shape.

## 2026-12-22 — `tag-check`: which tags do repositories really carry?

`hack/tag-check.py` answers "which key=value tags do these repositories carry on GitHub, and are they the expected ones?" for
any organization and any keys. It sends `GET` only (property definitions, property values, repository list), reads the token
from `GH_TOKEN` or `GITHUB_TOKEN`, sends it only to the `--api-url` host and refuses redirects and foreign next links. Exit 0 as
expected, 1 a difference, 2 could not check (403 and 404 on the values list included). `hack/tag-check-test.py` runs offline with
an injected HTTP function, in the CI job `kinds-selectable` (no new check name). `docs/usage.md` gains a section on tags as
custom properties: the mapping, GitHub's limits for keys and values, the order, the two token permissions, and a warning that
tags on a public repository can be read by anyone. No change to `chart/`. Its logic was run once,
read-only, against a real organization that had no definitions yet; a run that finds real tags is still to come.

## 2026-12-21 — Config chart gains `kinds`

`github-provider-kog-config` rendered a hardcoded `RepositoryConfiguration` and `PullRequestConfiguration`, so a platform team
that needed a Configuration for another kind (a parent cluster's `CustomPropertyConfiguration` reading its own Secret, a tenant
child's `RepoCustomPropertyValueConfiguration`) had to write its own chart. It now takes a `kinds` value, the same Kind names as
the main chart's, and renders one `<Kind>Configuration` per entry with the same metadata and spec. The default
`[Repository, PullRequest]` renders byte for byte what 0.25.0 renders (`helm template` before and after, `diff` empty).
`values.schema.json` types `kinds` as an array of the 34 names (`uniqueItems`, `minItems: 1`). `hack/assert-config-chart.py`
(CI job `config-chart-matches`) now requires that enum to equal the main chart's `kinds` enum, pins the default, and renders every
kind of the enum. No change to `chart/`, no floor change. Each listed kind must also be served by github-provider-kog's `kinds`
in the same cluster, because oasgen-provider generates a Configuration CRD only for served kinds.

## 2026-12-20 — CI layer `cpv`: is a changed `RepoCustomPropertyValue` put back?

New `oasgen-validate` layer, the eighth (`hack/oasgen-validate/cpv`, `run.sh` plus `fake.py`). It measures what the design says
but nothing had measured: compareScope `updatable` plus a findby by `property_name` over the unpaged listing should put back a
value changed on GitHub with one `PATCH`, put back a value unset on GitHub (absent from the listing) with one `PATCH`, and leave a
different property that no CR owns alone, because GitHub's `PATCH` merges. Earlier measurements covered the CRD shape, order, case
and delete only. The fake follows the live measurements (set properties only in the listing, `multi_select` values sorted, merge,
`null` unsets, 422 `Unexpected property`) and has a test-only admin endpoint outside `/repos`, marked in its log, so an out-of-band
change is never counted as the controller's `PATCH`. 45 expectations, counts printed; the definitions come from `CustomProperty` CRs and the fake also models the organization schema routes, GitHub's 422 texts and seeded repositories, so it can be reused; `docs/oasgen-validation.md` lists them and
`docs/usage.md` cites the layer. First CI run: the restore itself passed (28 of 30); the two Ready checks read the condition at the instant the fake saw the `PATCH` and found `False`, because Ready lags the write by one observe, so the layer now waits for Ready=True (up to 420 s, inside the counted window) instead.

## 2026-12-20 — New kind `RepoTopics`: the topic set of one repository

Kind count 33 to 34. One CR per repository holds the repository's complete topic set (spec `owner`, `repo`, `names`). GitHub has
one write, `PUT /repos/{owner}/{repo}/topics`, which replaces the whole set (`names` required; repository create and update
bodies have no topics field), so create and update are that `PUT`, observe is a `get` on the same path, and delete is the same
`PUT` with `names: []` through a `requestTransform` (deleting the CR clears every topic; `krateo.io/deletion-policy: orphan` is
the opt-out). No identifiers (the repository is the key, in the path, like `AutomatedSecurityFixes`); `status.names` shows what
GitHub holds. `compareScope: updatable`.

Measured against GitHub on a throwaway repository, 2026-12-20: a repository with no topics answers 200 `{"names":[]}`, never 404,
so absence is a `notFoundBody` (`(.names | length) == 0`) and `names` needs `minItems: 1` (a CR that wants no topics is a deleted
CR). GitHub lowercases (`Beta-Upper` is stored as `beta-upper`), de-duplicates (`dup, dup, solo` is stored as `dup, solo`) and
answers 422 for more than 20 topics, more than 50 characters, an underscore and a leading hyphen; a leading digit, 50 characters
and 20 topics are accepted. The asset therefore admits only `^[a-z0-9][a-z0-9-]{0,49}$`, at most 20, no duplicates, at least
one: anything else would be rewritten (the CR would differ from GitHub for ever) or refused (retried for ever). GitHub's own
description declares none of these limits.

The order GitHub returns is its own: for one set `PUT` in two different orders a `GET` returned `aardvark, kubernetes,
kog-probe-aa1-unique, kog-probe-zq7-unique` both times, while `GET /repos` listed the same set alphabetically. A positional
comparison would `PUT` again at every resync (oasgen-provider#617, open for non-set arrays). The marker oasgen reads is
`uniqueItems: true` on an array of scalar items in the **update verb's request body** (`collectSetTypedArrayPaths` in
`go/rest-dynamic-controller/internal/tools/client/clienttools.go`, called through `SetTypedArrayPaths` from `restResources.go`; the
same code at tags 1.14.0 and 1.17.0). crdgen renders it as `x-kubernetes-list-type: set` (a structural schema refuses
`uniqueItems: true` itself), which the API server enforces, so duplicates are refused at admission without a CEL rule. It is
present at the floor, so the floor stays at oasgen-provider 1.14.0. Read from the source at both tags; the new `topics` layer of
`oasgen-validate` (fake GitHub that returns the names reverse-sorted, lowercases and de-duplicates) measures it in CI at the floor.

The CRD plural is `repotopics` (the kind name ends in `s`, as `AutomatedSecurityFixes` does: `automatedsecurityfixes`); it
collides with no Kubernetes built-in. Two exception rows registered in `hack/oas-adherence-exceptions.yaml`: the dropped `page`
and `per_page` query parameters of the `get` (a spec field `page` would make a CR read an empty page as absent), and
`unique-added` on `names`. The pattern, `minItems` and `maxItems` are not compared by the adherence check and are recorded in the
asset and in `docs/usage.md`.

## 2026-12-19 — Docs: resource kinds are served at `github.krateo.io/v2022-11-28`, not `v1alpha1`

Docs only. `api.md` said the generated kinds use group version `v1alpha1`, and six `usage.md` examples (`Repository`, `Team`,
`RepoRuleset`, `ActionsVariableRepo`, `Issue`, `CustomProperty`) carried `apiVersion: github.krateo.io/v1alpha1`, which a
cluster does not serve for those kinds. oasgen-provider takes the CRD version from the OpenAPI `info.version`, and every file in
`chart/assets/` sets `2022-11-28`; CI run 50429007548 (oasgen 1.16.0) logged `CR version v2022-11-28`, read from the live
`PullRequest` CRD. Only the `<Kind>Configuration` kinds are `v1alpha1`, which is unchanged. `chart/samples/` was already correct.

## 2026-12-09 — CreateRefusedPersistently measured against its annotation clock (oasgen-validate `crp` layer)

Docs: the `Terminal Ready reasons` table and bullet said the one-hour period is anchored on Ready's `lastTransitionTime` and that
upstream only plans an annotation. Both were wrong for every supported version: `krateo.io/create-refused-since` shipped in
oasgen-provider 0.96.0 (oasgen-provider#940) and is written once at the first refused create, never rewritten or cleared. New
`crp` layer in `oasgen-validate` (fake vendor, kind, no credential), run on the chart floor 1.14.0 in GitHub CI (run
48192874932, 11 of 11 expectations pass; the other five layers also pass): the annotation appears at the first refused POST and
never changes (378 samples); a `DeployKey` refused with 422 reported `CreateRefusedPersistently` 3706 s after it, after 129
refused POSTs; a 300 s listing outage on a `PullRequest` (Ready `Unknown`/`ObserveFailed`) did not move the clock, and its report
arrived 3706 s after the annotation; once the vendor accepted the create the `DeployKey` was `Ready=True` after 20 s with no spec
change, `krateo.io/external-create-succeeded` was written and the annotation remained; a control `DeployKey` never got either.
The 1.8.7 figure (3721 s) measured the wrong clock and is marked superseded. `CorrelationTokenMissing` stays not measured.
Refs krateo-blueprints/github-provider-kog#188.

## 2026-12-08 — Paginated findbys end on GitHub's `Link` header; the floor moves to oasgen-provider 1.14.0

`Collaborator`, `PullRequest` and `UserRepository` walk their findby with `pagination.type: pageNumber`, `pageSize: 100`,
`maxPages: 50` and had no `response` block, so oasgen ended the walk with the short-page rule (a page with fewer than `pageSize`
items is the last). oasgen-provider 1.14.0 removes that rule
([oasgen-provider#1242](https://github.com/krateo-platformops/oasgen-provider/issues/1242), merged upstream): a `pageNumber`
findby with no `response` end signal is refused at runtime, in the observe and in delete-identifier recovery, and generation
records the warning code `PageNumberWithoutEndSignal` in the RestDefinition's `status.schemaWarnings`. These three kinds would
sit at `Ready=Unknown`/`ObserveFailed` with a Warning event naming the field. Ordinary deletion still works.

Each of the three now declares `pageNumber.response.header: {name: Link, matches: 'rel="next"', absentMeans: lastPage}`.
In 1.14.0 the header is authoritative both ways: present with `rel="next"` means more pages, present without it means the last
page, and absent means whatever `absentMeans` says (`lastPage` or `indeterminate`, default `indeterminate`); a short page ends
nothing. GitHub omits `Link` entirely when a result fits on one page (measured live 2026-12-08: 3 branches and 4 open PRs at
`per_page=100` carried no `Link` header; `per_page=2` carried `rel="next", rel="last"`; the last page of a multi-page walk carried
only `rel="prev", rel="first"`), so without `absentMeans: lastPage` every lookup of 100 items or fewer would be Indeterminate.
The header, not `response.body.totalItemsPath`, because GitHub's bare-array list endpoints have no total and the header branch is
immune to page-size clamping (`per_page=200` is clamped to 100 and `rel="next"` still follows, measured the same day). Caveat: an
intermediary that strips `Link` from page 1 of a multi-page collection would make the walk report the collection complete.
`pageSize: 100` and `maxPages: 50` are unchanged.

- **Floor raised from 1.8.6 to 1.14.0** (owner-approved), in `Chart.yaml` (description, annotation, comment), the README and the
  docs. `absentMeans` does not exist in the RestDefinition CRD before 1.14.0, and the `pageNumber` schema there neither preserves
  unknown fields nor declares `additionalProperties`, so on an older CRD the field is pruned silently, `kubectl` reports success and
  every single-page lookup goes Indeterminate. 1.14.0 implies the older floors (1.8.6 for the `BranchProtection` empty body, 1.5.0
  for `identifierComparison`, 0.76.0, not 0.77.0). `hack/floor-admit.sh` and `hack/floor-runtime.sh` read the floor from the annotation,
  so they now test 1.14.0 without an edit. The installer must apply the `oasgen-provider-crds` 1.14.0 chart before, or in the same
  edit as, this chart: [upgrading](./upgrading.md#upgrading-to-the-next-release-oasgen-provider-1140-first-or-in-the-same-edit).
- **No template guard.** A Helm `lookup` of the RestDefinition CRD was considered, to fail the render when the CRD lacks
  `absentMeans`. It was not added: Helm's `lookup` returns an error, not an empty result, when the caller may not `get` CRDs, so the
  guard would fail installs that run without that permission. The pre-upgrade check in the upgrading runbook reads the live CRD instead.
- **New validation layer `pagelink`** in `hack/oasgen-validate/` ([oasgen-validation](./oasgen-validation.md)): a fake GitHub that
  sends `Link` the way GitHub does, the `PullRequest` RestDefinition from the checkout, single page without `Link`, a 105-PR walk
  with the PR on page 2, an absent PR (both pages, one POST), a single page with the target absent (one create), a read of all 33 RestDefinitions for `PageNumberWithoutEndSignal`, and
  a control phase with `absentMeans: indeterminate`: a single page with the target present is still adopted (a match ends the walk
  before the end signal is read), a single page with the target absent is not created, and the multi-page verdicts stay the same. Not yet run: it needs oasgen-provider 1.14.0, which was not published when this was written.
- **The pull-request run of `oasgen-validate` now uses the chart's floor**, read from `Chart.yaml`, instead of a fixed 1.11.0.

The entries below that say "short page" are history.

## 2026-12-08 — oasgen-validate: four oasgen-provider harnesses move into GitHub CI

Four kind-cluster test harnesses that validated an oasgen-provider release against this chart ran only on a maintainer's machine.
They are now `hack/oasgen-validate/<layer>/` and one workflow, `.github/workflows/oasgen-validate.yaml`, runs them on GitHub:
`gh workflow run oasgen-validate.yaml -f oasgen_version=X.Y.Z`. How to run it and read the result: [oasgen-validation](./oasgen-validation.md).

- **Layers**, one kind cluster each, in parallel: `f901` (a create with no HTTP status on a findby kind, oasgen-provider
  [#901](https://github.com/krateo-platformops/oasgen-provider/issues/901)), `unans1019` (a permanently unanswerable existence
  check, [#1019](https://github.com/krateo-platformops/oasgen-provider/issues/1019)), `rcverbs` (undeclared verbs and the drift
  latch) and `ifv` (`Issue.issue_field_values`). The expectations are unchanged from the local harnesses; at oasgen-provider
  1.11.0 they are 10, 28, 67 and 16.
- **No credential and no outside service**: the fake GitHub runs as a pod from a digest-pinned `python:3.12-alpine` and the Secret
  holds `dummy-not-a-credential`. Each harness takes `--context kind-<name>` and refuses any other context.
- **Triggers**: `workflow_dispatch` with a required `oasgen_version`, and a pull request that touches the harnesses or the workflow,
  which runs the layers at 1.11.0, the known-good baseline.
- The chart now comes from the checkout, not from a clone's `origin/main`, so a pull request validates its own chart.

## 2026-12-08 — RepoCustomPropertyValue: the 33rd kind (#201)

A kind for the value of one organization custom property on one repository (`PATCH`/`GET /repos/{owner}/{repo}/properties/values`).
`Repository.spec.custom_properties` stays create-only (previous entry); this kind covers changing values afterwards.

Design, decided by the owner and measured before it was written:

- **One CR per property per repository** (`owner`, `repo`, `property_name`). GitHub merges a `PATCH` (properties not listed are
  untouched), so CRs for different properties do not interfere. GitHub's list body is built by a `requestTransform`.
- **`value` or `values`, exactly one.** GitHub's `value` is a string or an array. The asset splits it: `value` (string, for string,
  single_select and true_false properties) and `values` (array, `uniqueItems: true`, for multi_select), with the CEL rule
  `has(self.value) != has(self.values)`. GitHub returns multi_select values sorted; `uniqueItems` makes oasgen compare them as
  a set, so the order in the CR does not matter.
- **Delete unsets**: the same `PATCH` with `value: null` (idempotent at GitHub). `krateo.io/deletion-policy: orphan` keeps the value.
- **Observe** is a findby over the unpaged `GET` array by `property_name`, with `identifierComparison: caseFold` (property names are
  case-insensitive at GitHub) and a `responseTransform` that reshapes an array item into `values`. GitHub omits unset properties,
  so `notFoundBody` is a guard.
- **`absenceIsAuthoritative` is declared** (`lookupIsComplete`, `matchFieldsAreImmutable`; assertions measured true). In released
  oasgen-provider it affects create recovery only; delete verification gains it with
  [oasgen-provider#1236](https://github.com/krateo-platformops/oasgen-provider/issues/1236) (not released). Until then, delete the
  value CRs before their `CustomProperty`; a delete that hangs on 422 `Unexpected property` is released by re-creating it.
- `compareScope: updatable`, `additionalStatusFields: []`, no `default` anywhere in the asset.

Measured: live against GitHub in a scratch test org (2026-12-08, one throwaway private repository, deleted afterwards) for the
messages and behaviours listed in usage ("RepoCustomPropertyValue"); fake-vendor run on oasgen-provider 1.11.0, 51 of 51
expectations (CRD shape, order, case, delete, token scan). Checks added: `hack/oas-adherence-exceptions.yaml` (3 entries, all
category C), `hack/cel-rule-examples.yaml` (4 examples).

Chart `version` is the release tag, so no version moves here. `krateo.io/requires-oasgen-provider` is unchanged (`>= 1.8.6`):
the fake-vendor suite passed at the declared floor (oasgen-provider 1.8.6) and on 1.11.0, so the floor is unchanged.

## 2026-12-07 — Repository custom_properties: create-only, measured on 1.11.0

`Repository` `spec.custom_properties` comes from the create body (`POST /orgs/{org}/repos`) and is not in the update body
(`PATCH /repos/{org}/{name}`); the CRD field is `type: object` with `x-kubernetes-preserve-unknown-fields: true`. Measured on
oasgen-provider 1.11.0, chart 52208a0, kind with a fake GitHub serving the Repository asset's routes, `compareScope: updatable`
(#202):

| Step | Observed |
| --- | --- |
| Create with `custom_properties: {team: alpha}` | 1 POST carrying it; Ready=True; no PATCH after create |
| Control: edit `description` | 1 PATCH `{"default_branch":"main","description":"edited description"}`; Ready back to True |
| Edit `custom_properties` to `{team: beta}` | within about 1 s one PATCH of `default_branch` and `description` only (no `custom_properties`); then Ready=False, `SpecChangeOutsideCompareScope`, "spec.custom_properties changed at generation 3; spec.custom_properties is outside this kind's compareScope, so the change is never compared; revert it or widen compareScope"; held 420 s; Synced=True; GitHub still `{team: alpha}` |
| `UpdateBodyComplete` in that state | True, "0 of 2 request-body paths were pruned from the last update"; no mention of `custom_properties` |
| Revert to `{team: alpha}` | one more PATCH of the same two fields; Ready=True after 17 s |

Decision: documentation only, no behaviour, template, asset key or schema change. Values take effect only at creation; to
change them on an existing repository use GitHub directly, or wait for the planned kind tracked in #201 (not available).
Docs: usage, "`custom_properties` is create-only".

## 2026-12-07 — PullRequest sort=long-running: vendor text vs measured behaviour

GitHub's description of the `sort` parameter of `GET /repos/{owner}/{repo}/pulls` (github/rest-api-description commit
b92256c, `descriptions/api.github.com/api.github.com.json`) says: "`long-running` will sort by date created and will limit
the results to pull requests that have been open for more than a month and have had activity within the past month." The
chart text says `spec.sort` and `spec.direction` only reorder the findby list, so this was checked against the live API
(throwaway private repo, deleted afterwards, 2026-12-07T21:44Z). One pull request was opened seconds before listing;
`GET .../pulls?state=open&per_page=100` returned it for every row:

| Request | Fresh PR listed |
| --- | --- |
| `sort=created` | yes |
| `sort=updated` | yes |
| `sort=popularity` | yes |
| `sort=long-running` | yes |
| `sort=long-running&direction=asc` | yes |
| `sort=long-running&direction=desc` | yes |
| no `sort` | yes |

Limits: one pull request (n=1), and the "open for more than a month" half was not tested, so whether an old, inactive pull
request is hidden by `long-running` is unmeasured. Decision (#203): the enum is unchanged and no behaviour changes; the asset,
the RestDefinition comment and the usage docs now state the vendor text and the measurement.

## 2026-12-07 — 0.22.1: measured on oasgen-provider 1.9.0

Chart 0.22.1 was released 2026-12-07 (tag on commit 53fc8b9; floor annotation unchanged, `>= 1.8.6`). Measured 2026-12-06/07 on kind
with a fake GitHub, oasgen-provider 1.9.0: validation chain 6 of 6 layers (render diff against 1.8.7 empty, strict admission
32 of 32, install with 32 RestDefinitions Ready, controller layers), findby test 36 of 36. Chart 0.22.0 and earlier on 1.9.0
send the PullRequest findby list request without `sort` and `direction` (`page=1&per_page=100&state=open`) and warn
`findby query parameter "sort" has no explicit mapping` (same for `"direction"`), on that RestDefinition only. 0.22.1 sends both
(`direction=asc&page=1&per_page=100&sort=created&state=open`), has no warning, and generates identical CRDs (64). On 1.8.6 and
1.8.7 the two chart versions behave the same. Upgrade the chart to 0.22.1 or later before, or together with, oasgen-provider 1.9.0:
[oasgen-provider 1.9.0 needs chart 0.22.1 or later](upgrading.md#oasgen-provider-190-needs-chart-0221-or-later).

## 2026-12-06 — PullRequest: explicit findby mapping for sort/direction; CreateRefusedPersistently measured

Chart: the PullRequest findby verb now carries `requestFieldMapping` (`inQuery: sort` from `spec.sort`, `inQuery: direction`
from `spec.direction`). oasgen-provider 1.9.0 stops filling findby query parameters from same-named fields
(krateo-platformops/oasgen-provider commit 59e7511) and warns at generation time about a findby query parameter with no
explicit mapping; without the mapping, sort/direction would silently stop being sent on 1.9.0. Measured on kind with a fake
vendor, oasgen-provider 1.8.6 and 1.8.7: an explicit inQuery mapping on the findby verb is honoured. A mapping sourced from
`spec.direction` made the request carry `sort=asc` while `spec.sort` was created, and removed `spec.sort` from the generated
CRD; a mapping sourced from `spec.sort` itself kept the generated CRD byte-identical to the unmapped one and sent
`sort=created`. So the source must be the same-named spec field. CRD unchanged (measured byte-identical with the
self-sourced mapping). Docs in usage say sort/direction are sent through an explicit mapping.

Docs: `CreateRefusedPersistently` was reached on oasgen-provider 1.8.7 (kind, fake vendor): a `DeployKey` whose every create was
answered 422 reported it 3721 s after Ready's `lastTransitionTime` (threshold: one hour, `DefaultCreateRefusalReportAfter`),
after 130 create attempts; retries continued after it (2 in the next 60 s); no `Ready=Unknown` in the window and
`lastTransitionTime` constant. This supersedes the 20-minute non-result. Per upstream the hour restarts on any `Ready=Unknown`
(upstream plans a write-once annotation anchor), and it clears when the vendor accepts the create with no spec change; the
clearing is not measured here. Refs krateo-blueprints/github-provider-kog#188.

## 2026-12-06 — docs: correction, kubectl wait does not fail early on terminal Ready reasons

The entry below this one (PR #187) claimed that from oasgen-provider 1.8.7 a Helm `--wait` or `kubectl wait` on
`CorrelationTokenMissing`, `SpecChangeNoUpdateVerb`, `SpecChangeOutsideCompareScope` or `CreateRefusedPersistently` fails
at once. That was wrong for `kubectl wait`. Measured on kind (in-cluster fake vendor), oasgen-provider 1.8.7 and 1.8.6:
`kubectl wait --for=condition=Ready --timeout=120s` on a CR held in `SpecChangeNoUpdateVerb` ran to its 120 s timeout
(exit 1) on both versions, for `DeployKey` and `RepoDeployment`. Editing `DeployKey` `spec.title` or `RepoDeployment`
`spec.description` gave `Ready=False`/`SpecChangeNoUpdateVerb` within 1 s, held for 300 s with nothing sent to GitHub,
and returned to `Ready=True` on revert, identically on both versions. Not measured: Helm `--wait` on these states and
`CorrelationTokenMissing`. `CreateRefusedPersistently` was not reached in a 20-minute test with every create answered
422 (46 retries, reason stayed `Creating`); the condition that produces it is not known to this repo. The usage section
is now [Held Ready reasons](usage.md#held-ready-reasons-classified-terminal). Refs krateo-blueprints/github-provider-kog#188.
Upstream withdrew the waiter definition the same day; the docs now describe terminal as a classification with no identified consumer.

That last statement was also wrong. The consumers were identified from source: plumbing's Helm 4 wait reader
(`helm4/wait.go` in krateo-platformops/plumbing) reports a CR in a `*.krateo.io` group with a terminal reason as failed, and
the composition-dynamic-controller child-health rollup in krateo-platformops/core-provider maps a child at `Ready=False` with
`CreateRefusedPersistently`, `SpecChangeNoUpdateVerb` or `SpecChangeOutsideCompareScope` to a failed child. Neither was measured
here. The behaviour depends on those components, not on oasgen-provider; the usage section is rewritten accordingly.

## 2026-12-06 — docs: oasgen-provider 1.8.7 terminal Ready reasons (waits fail at once) (corrected above)

From oasgen-provider 1.8.7, `CorrelationTokenMissing`, `SpecChangeNoUpdateVerb`, `SpecChangeOutsideCompareScope` and
`CreateRefusedPersistently` are terminal: a Helm `--wait` or `kubectl wait` on one fails at once instead of waiting out its
timeout (on 1.8.6 and earlier it runs to the timeout). New canonical section
[Terminal Ready reasons](usage.md#held-ready-reasons-classified-terminal) in usage, linked from the places that
describe these reasons. Measured on 1.8.7 (kind): an `Issue` `issue_field_values` edit reports
`Ready=False`/`SpecChangeOutsideCompareScope`, no PATCH carries the field over 420 s, and the CR returns to `Ready=True`
within 400 s of reverting the edit, so the condition behaves as on 1.8.6. `SpecChangeNoUpdateVerb`,
`CorrelationTokenMissing` and `CreateRefusedPersistently` were not measured on 1.8.7; `PullRequest` `sort`/`direction`
was measured on 1.8.2 only.

## 2026-12-06 — ci: guard the runtime part of the oasgen-provider floor (BranchProtection empty body)

`hack/floor-admit.sh` proves only that the declared floor admits the RestDefinitions; the `>= 1.8.6` part is runtime
behaviour (below), which admission cannot see. `hack/floor-runtime.sh` now runs oasgen-provider (and its CRDs chart) at the
floor from Chart.yaml in the `oas-adherence` job's kind cluster, installs this chart with only `BranchProtection` and
`githubBaseUrl` pointing at a fake GitHub (`hack/fake-github.py`, stdlib, in the cluster, plain http: the host policy
permits the document's own scheme and `spec.serverURL` is the document's server), creates a `BranchProtection` with only
`configurationRef`, `owner`, `repo` and `branch`, and requires the first create PUT body to be exactly the four nulls and the
CR to be Ready. The negative control repeats it on oasgen-provider 1.8.5 and must see a PUT without a body, a 422 and no
Ready, else it fails with "floor-runtime guard blind". It is a new step of the existing job, not a new check name.
Closes krateo-blueprints/github-provider-kog#183.

## 2026-12-06 — feat!: drop the enforce_admins default; oasgen-provider floor raised to 1.8.6

`enforce_admins: default: false` existed only because rest-dynamic-controller skipped the `requestTransform` on an
empty assembled body (oasgen-provider#1130), so the four required-and-nullable members never became explicit nulls.
oasgen-provider 1.8.6 (#1132, f821b68) runs the transform on an empty body. This change removes the default, its
`defaults:` entry in `hack/oas-adherence-exceptions.yaml`, and swaps the default-scan control in
`hack/assert-cel-rules.py` for a must-detect injection plus a no-default regression check.

Measured live 2026-12-06 (kind cluster, throwaway GitHub repository, oasgen-provider 1.8.6 against 1.8.5 as control,
chart at 0a47000). A `BranchProtection` with no body fields (only `configurationRef`, `owner`, `repo`, `branch`):
on 1.8.6 the create PUT body was `{"enforce_admins":null,"required_pull_request_reviews":null,"required_status_checks":null,"restrictions":null}`,
GitHub accepted it, the CR became Ready and `enforce_admins` read back `enabled: false`; on 1.8.5 GitHub answered 422 on
every attempt (131 PUTs in about 22 minutes), the CR was never Ready and the branch stayed unprotected. A CR with only
`required_status_checks` set worked on both versions, with explicit nulls sent for the other three. So without the
default, oasgen-provider below 1.8.6 cannot create an all-empty `BranchProtection`.

Decision (the maintainer): the default is dropped and the `requires-oasgen-provider` floor is raised from `>= 1.5.0` to
`>= 1.8.6`. The reason is runtime, not admission: 1.8.5 and 1.8.6 render byte-identical CRDs for this chart and both
admit all 32 RestDefinitions, so `hack/floor-admit.sh` (which keeps `NEG_VERSION=1.4.0` for `identifierComparison`)
proves only the 1.5.0 admission part; this measurement is the evidence for 1.8.6. Upgrade note: docs/upgrading.md.

## 2026-12-05 — fix(chart): oasgen-provider floor raised to 1.5.0; CI admits every RestDefinition against it

Chart 0.17.0 (#152, c1853f7) made `rd-collaborator.yaml` and `rd-userrepository.yaml` set
`identifierComparison: caseFold` on a verb. That `RestDefinition` field exists from oasgen-provider 1.5.0, but chart
0.17.0 through 0.21.0 kept declaring `>= 0.76.0, != 0.77.0`. Measured 2026-12-05: a server-side dry run with
`--validate=strict` of main's 32 RestDefinitions against the published oasgen-provider-crds chart accepts 30 of 32 on
0.98.0 (both refused: `strict decoding error: unknown field "spec.resource.verbsDescription[2].identifierComparison"`),
30 of 32 on 1.4.0 (same), 32 of 32 on 1.5.0; on every run a wrong-type field and an unknown field were both refused.

Decision (owner): the floor is `>= 1.5.0` (the 0.77.0 exclusion is implied and dropped). The tags cannot be re-cut, so
0.17.0 through 0.21.0 are documented as a known issue in `docs/upgrading.md`, with no retraction.

Also measured, BranchProtection on oasgen 0.98.0 with chart 0.21.0: `contexts` only, and `checks` with and without
`app_id`, all converge (1 create PUT, a control edit is 1 PUT). A CR with both `contexts` and `checks`, or neither, is
admitted below 1.8.4 (no CEL), GitHub answers 422, the CR shows `create failed: ... 422` and is never Ready, nothing is
written (read-back 404 "Branch not protected"), but the controller retries the create: 46 refused PUTs per CR in about 7
minutes (about 6 per minute), which spends the token's GitHub rate limit. From 1.8.4 such CRs are refused at admission.
The CEL rules stay optional, not part of the floor; usage and api docs now state the retry cost.

New CI guard (`hack/floor-admit.sh`, steps of the `oas-adherence` job, which already has a kind cluster): it reads the
floor from the `krateo.io/requires-oasgen-provider` annotation, installs the oasgen-provider-crds chart at that version
in its own kind cluster, and requires every rendered RestDefinition to pass a server-side strict dry run, with two
controls that must be refused (wrong type, unknown field). A negative control runs the same admission against 1.4.0 and
requires at least one refusal, so a blind guard fails.

## 2026-12-05 — Collaborator: fieldMapping retention rule scope recorded (comment only)

- The comment above the `status.role_name` identity entry in `rd-collaborator.yaml` now records the exact scope of oasgen's retention
  rule (`equalPath(src, dst) || dstKeys[pathKey(src)]`): the `spec.`/`status.` prefix is stripped before comparing, protection is by
  exact path (a parent-key entry does not protect a nested key), and protection is per action (an entry under another verb protects
  nothing). Upstream: oasgen-provider#1141. No behaviour change.
- **Audit**: the chart has exactly 2 response-direction fieldMapping entries, both in Collaborator under findby, both on the root key
  `role_name`, so neither limit applies today.

## 2026-12-05 — release-notes: shared workflow 2.3.2 -> 3.8.1, `announce` dispatch input

- Pinned `krateo-platformops/.github` release-notes at b963a32 (3.8.1; the annotated tag dereferences to that commit). Inputs are
  unchanged except the added optional `announce` (auto/true/false, default auto, passed as `|| 'auto'` because the reusable refuses
  an empty value). A generation fallback now ends the run red instead of green; auto never announces a reclaim, and the Slack and
  feed sinks require generated notes. Rehearsal: dispatch on an existing tag, expected red while the org's Claude quota is exhausted.

## 2026-12-05 — BranchProtection: `UnmodelledKeysPresent` warning is expected for contexts/checks

- **Measured** (kind, oasgen-provider 1.8.4, throwaway repository, 2026-12-05): every `BranchProtection` create and update emits a
  Warning event, reason `UnmodelledKeysPresent`, naming `spec.required_status_checks: contexts` for a CR that sets `checks` and
  `: checks` for one that sets `contexts`. The CRs reconciled correctly: one create PUT, zero updates over 6 observations, read-back
  as declared (app pin kept); a contexts edit sent a body with `contexts` only. Documented as expected and harmless, with a warning
  not to declare the field partial (the merge would add the other key and GitHub would answer 422). Upstream:
  oasgen-provider#1133.

## 2026-12-05 — BranchProtection: `required_status_checks.checks` modelled; exactly one of contexts/checks

- **`checks` (`[{context, app_id}]`) is modelled** beside `contexts`, item schema as GitHub declares it (`context` required,
  `app_id` integer, no `default`, no `maxItems`). `contexts` is no longer `required` (`strict` is), and the object carries
  `has(self.contexts) != has(self.checks)` as an `x-kubernetes-validations` rule. Enforced at admission from oasgen-provider
  1.8.4; older oasgen drops it silently and GitHub's 422 surfaces on the CR.
- **Measured** (PUT, throwaway repository, 2026-12-05): contexts only 200; checks only, contexts omitted, 200; `contexts: []` with
  checks 422; contexts with checks 422; strict alone 422. GET returns both forms; a contexts-only PUT or a check without `app_id`
  gives `app_id` null. A pinned check followed by a contexts-only PUT naming the same context kept its `app_id` (a changed list
  was not tested).
- **Drift**: the get `responseTransform` now also returns `checks` (sorted by `context`, `app_id` kept). The comparison walks only the
  CR's keys (read in rest-dynamic-controller `comparison.go`), so a contexts-only CR does not compare `checks`, a checks-only CR
  does not compare `contexts`, and an entry without `app_id` is compared on `context` alone. Not measured live: a reconcile on a real
  repository, `app_id: -1`, and a contexts PUT that changes the list.
- Adherence: the exception for the dropped `checks` is removed; a `required-dropped` exception for `contexts` cites the measurement.
  The "DATA LOSS - capability gap" row for `checks` is gone from the configuration page.

## 2026-12-05 — retracted-versions.yaml is validated in CI

- **`lint.yaml` (job `config-chart-matches`) now runs `.github/scripts/check_retracted_versions.py`**, vendored from
  `krateo-blueprints/krateo-gcp-blueprint` (code identical, docstring adapted), first its self-test and then the real file. The installer's retraction gate fails
  closed on a malformed `retracted-versions.yaml`, so a bad entry must fail in this repository first. It checks that each entry
  gives exactly one of `version`/`versions`, a non-empty list, a `use` that is not itself retracted, and only charts this
  repository publishes (`github-provider-kog`, `github-provider-kog-config`, read from `Chart.yaml`). The file stays `retracted: []`.

## 2026-12-05 — Admission-time CEL rules: PullRequest title-or-issue, Environment prevent_self_review

- **Two cross-field rules are now `x-kubernetes-validations` on the create/PUT body root of their assets.** `PullRequest`
  refuses a spec with neither `title` nor `issue` (`has(self.title) || has(self.issue)`), and `Environment` refuses
  `prevent_self_review: true` without a non-empty `reviewers` list. Both are enforced at admission from oasgen-provider 1.8.4
  (measured 2026-12-05) and dropped silently on older oasgen, where GitHub's 422 (PullRequest) or a CR that never converges
  (Environment) remain the only checks. No behaviour change on older oasgen. `head`/`base` stay `required`; no `maxItems`.
- **New CI check `hack/assert-cel-rules.py`** (with `hack/render_crds.py`, `hack/cel-rule-examples.yaml`): it renders the chart
  through oasgen-render 1.8.4 (pinned by digest) and requires every authored rule in the generated CRD, because oasgen drops a
  rule the apiserver would refuse to compile and reports it only as a render warning (oasgen-provider#1121). It also fails a
  vacuous rule (a `has()` on a field the CRD requires) and runs each rule's refused/admitted examples with
  `kubectl create --dry-run=server` on a kind cluster.
- **BranchProtection `checks` is not in this change** and stays held.

## 2026-12-02 — Issue `issue_field_values` restored on create only (PENDING MEASUREMENT)

- **`Issue` create (`POST`) body carries `issue_field_values` again**, as GitHub's description declares it at
  `github_oas_commit`, with the `value` `oneOf` string | number | string-array kept and no `default`. It is create-time only,
  like `labels` and `assignees` (the maintainer, 2026-12-02): GitHub takes `[{field_id, value}]` but returns
  `[{issue_field_id, issue_field_name, node_id, data_type, value, ...}]` (multi-select values in `multi_select_options`),
  so a compared field would never converge. The create entry (row 14, category D) is removed; the PATCH entry is now
  category B (not restored: drift), so D is empty.
- The claim under test: on current oasgen, crdgen renders such a union as `x-kubernetes-preserve-unknown-fields: true`
  with no `type`, which admits all three shapes (the blocker in oasgen-provider#563 was `type: object`).
- `issue_field_values` on create only (like labels/assignees); measured on kind against oasgen-provider 1.8.2: a string, a number or a list of strings is admitted by the CRD and reaches GitHub with its JSON type kept (`3` stays a number); an object or a boolean is also admitted but GitHub refuses it with 422, leaving the Issue `Ready=False`/`Creating` and retried in bursts of 6 every resync (about 120 failing requests an hour per Issue, no decay); `null` is refused at admission; editing the field after create gives `Ready=False`/`SpecChangeOutsideCompareScope`, nothing is sent, and reverting clears it; a resync with the field present, omitted or echoed back sends no update.
- The adherence list's "unmodelled" category is now empty.

## 2026-12-02 — findby filters on a mutable property of the target are a safety deviation

- **`Collaborator` `permission`, `PullRequest` `head`/`base` and `UserRepository` `visibility` reclassified D to A
  (safety), permanently.** The rule: a findby query parameter is safe to declare only when its value cannot
  disagree with the target's current state (an owner, an org, a parent scope, a page size). These filter on a
  mutable property of the target, so any bound value, from any source, can disagree with GitHub's current state.
  That hides the object from findby, and observe then re-creates it into GitHub's 422. Such a filter can exclude the target, and a findby that excludes the target reports the resource as
  absent (oasgen-provider#1090). Binding under another name
  would only give the same hazard another name.
- **D now holds only the two `Issue` `issue_field_values` entries**, blocked on oasgen-provider#563.

## 2026-12-02 — PullRequest sort/direction restored; "excludedSpecFields is immutable" corrected

- **`PullRequest` gains optional `spec.sort` and `spec.direction`** (GitHub's list query parameters, with
  GitHub's enums, no default). They are sent on the findby list request only and only reorder it; findby walks
  every page, so no value can hide a match. `head`/`base` stay held (they collide with spec fields).
- **`UserRepository` `before`/`since`/`type` reclassified D to A (safety).** They filter the list: a value can hide
  the repository from findby, the controller re-creates it, GitHub answers 422 "name already exists". `visibility`
  stays D (collides with `spec.visibility`).
- **Stale note corrected.** The exceptions file held these because `excludedSpecFields` is immutable. It has been
  mutable since oasgen-provider 0.72.0 (#666), and the chart floor is 0.76.0. Older entries in this log keep the
  wording that was true when written.
- **Edits after creation are reported, not applied.** `sort`/`direction` are only on the findby list, which `updatable` never compares, so changing them on an existing PullRequest has no effect; from oasgen 1.8.1 it shows Ready=False/SpecChangeOutsideCompareScope until reverted.
- Measurement on kind still to come.

## 2026-12-02 — oasgen 1.8.2: one event per update, edits during a controller outage

Measured on kind against oasgen-provider 1.8.2. Nothing in the chart changes; `docs/usage.md` has a new
section, *On oasgen-provider 1.8.2*.

- **One Normal event per update** (#1066): `UpdatedExternalResource` only; the second Normal
  `ResourceUpdated` is gone and now appears only as a Warning on update failures.
- **Unreturned spec edits reported** (#1064) for `fullSpec` kinds. No visible change here: `Autolink`'s GET
  returns every spec field, and `AutomatedSecurityFixes` and `Workflow` have only path-parameter spec
  fields. `SpecChangeNoUpdateVerb` still applies only to `DeployKey` and `RepoDeployment`.
- **Edits during a controller outage** are not reported or recorded as applied; the next successful
  update of that resource sends them (measured on `RepoContent`: one PUT carried both changes).
- **Still open:** #1058 (event message truncated at 1024 bytes), and the bare-singular `kubectl` names
  (same category on each kind and its Configuration, up to and including 1.8.2; #1084, unreleased, drops
  it). #1064 and #1066 are marked fixed in the 1.8.1 known-issues list.

## 2026-12-02 — kubectl examples use qualified resource names

Docs only; no chart template or version changes. Measured on kind with kubectl 1.36.2 against the CRDs
oasgen 1.8.2 renders: each generated kind and its `<Kind>Configuration` carry the same category, the
lowercase kind (`labels.github.krateo.io` and `labelconfigurations.github.krateo.io` are both `label`).
kubectl expands categories before resolving names, so a by-name command on the bare singular
(`kubectl get label my-label`, `kubectl get milestone x -o jsonpath=...`) fails with
`error: you must specify only one resource`, and without a name it silently lists both the resource and
its configuration objects. The qualified plural works on every oasgen release, including after the
planned oasgen change (#1084) that drops the per-kind category.

- **12 example lines changed** across `docs/examples.md`, `docs/usage.md`, `docs/design-pullrequest.md` and
  three `chart/samples/` comments, each now `<plural>.github.krateo.io`. `automatedsecurityfixes` needed it
  too: its plural equals its singular. Bare plurals elsewhere already resolve and were left alone.
- `docs/usage.md` has a short note after the first example explaining the form.

## 2026-12-01 — oasgen 1.8.1: drift latch restored, dropped spec edits reported

Measured on kind against oasgen-provider 1.8.1. Nothing in the chart changes; `docs/usage.md` has a new
section, *On oasgen-provider 1.8.1*.

- **Drift latch restored.** 4 update attempts and about 11 minutes (measured 658 s) before
  `DriftNotConverging`, as on 1.7.0; 1.8.0 latched after 2 attempts in about 5 minutes and could leave a
  resource stuck when GitHub applies a write late (#1052).
- **One latch warning.** A single `DriftNotConverging` Warning event instead of a `ResourceUpdated`
  Warning on every check (#1053).
- **New reason `SpecChangeNoUpdateVerb`.** Editing a non-compared spec field of `DeployKey` or
  `RepoDeployment` (no update verb, `identifiersAndStatus`) reports `Ready=False`, sends nothing and keeps
  `observedGeneration` at the previous generation; on 1.8.0 the edit was silently dropped. Revert it, or
  delete and recreate the CR.
- **Not covered:** `Autolink`, `AutomatedSecurityFixes` and `Workflow` (`fullSpec`) do not report it
  (#1064).
- **Stuck-create wording** for `PullRequest` and `Issue` corrected: reconciliation waits, deletion is
  released at once. Behaviour unchanged.
- **Still open:** #1058, #1064, #1066 (two Normal events per update). #1052 and #1053 are marked fixed in
  the 1.8.0 known-issues list.

## 2026-12-01 — oasgen 1.8.0: what changes for this chart

Measured on kind against oasgen-provider 1.8.0-rc.2, which has the same code as 1.8.0. Nothing in the
chart changes; the behaviour of the controllers does, and `docs/usage.md` now has a section, *On
oasgen-provider 1.8.0*, plus scoped notes at the passages it touches.

- **New `Ready` reason `CreateOutcomeUnanswerable`.** A started create whose existence check can never
  answer (here `Issue` and `Milestone`) used to read `CreateOutcomeUnknown` with "and never will". From
  1.8.0 it reads `CreateOutcomeUnanswerable`, same message, never escalates, needs a person.
  `CreateOutcomeUnknown` is now only the answerable, re-checked state, which still escalates to
  `CreateOutcomeUnresolved` after 15 minutes.
- **No delete verb: released at once.** `PullRequest` and `Issue` CRs are deleted immediately with a
  `DeleteNotDeclared` event and the GitHub object is kept, before any create-outcome wait. On 1.7.0 a stuck
  one was held at `DeletionWaitsOnCreateOutcome`. Re-applying is safe for `PullRequest` (its findby runs
  before any create), not for `Issue`.
- **No update verb: drift reported, never corrected.** `Autolink`, `AutomatedSecurityFixes`, `DeployKey`,
  `RepoDeployment` and `Workflow` show `Ready=True/UpdateNotDeclared`, send no update and never reach
  `DriftNotConverging` (below 1.8.0 they could, after about 11 minutes (the fifth check; measured 653 s on oasgen 1.7.0)).
- **Known issues** in 1.8.0: oasgen-provider#1052 (the drift latch can give up after 2 attempts in about
  5 minutes, fix planned in 1.8.1), #1053 (a latched CR warns on every check) and #1058 (an event message
  can be cut at 1024 bytes).

## 2026-12-01 — retired GHCR packages deleted

The two packages left over from before the 2026-09-09 rename are deleted: the chart
`charts/krateo-github-provider-kog` (one version, `0.1.11`) and the plugin image
`krateo-github-provider-kog-plugin` (`0.1.11`, plus 2 untagged versions). Both were last pushed on
2026-08-11 and were private. The plugin itself was removed in #8. The 2026-09-09 entry below already
said the old chart "can be deleted whenever someone wants to" and that the plugin image would go "when
the plugin goes".

Consumer check before deleting, 0 references each: the installer repository, an org-wide code search
across krateo-platformops and krateo-blueprints, every branch of krateo-blueprints/charts including the
operators index, and our integration cluster (pods and CompositionDefinitions, read-only).

Each delete answered 204, and each package now answers 404. The live packages,
`charts/github-provider-kog` and `charts/github-provider-kog-config`, are public and unaffected.

## 2026-11-30 — `PullRequest` reports `merge_commit_sha`

`PullRequest.status` gains **`merge_commit_sha`** (a string) via `additionalStatusFields`, so a
consumer that publishes a change as a pull request can validate the commit that actually landed.
Before the merge it is GitHub's test merge commit (it can change as the base moves and is null while
mergeability is computed); once `merged` is true it is the commit on the base branch: the merge
commit, the squash commit or the last rebased commit, by merge method. Consumers should gate on
`merged == true`. Like `merged` and `merged_at` it is a scalar on every response, never a spec field,
so it never enters drift or an update body, and the four identical `responseTransform` copies are
unchanged (they patch `head`/`base` only). It refreshes only while the CR keeps being observed.
Declared as a plain string, no `nullable` and no `default`, the way `merged_at` is.

Measured on kind with oasgen-provider 1.7.0 and a fake GitHub (no real token; the harness is outside the
repo). The CRD types `status.merge_commit_sha` as string. Phase 1 (open, sha null): Ready=True with
`status.number` 7, Synced never False, and none of the 4 snapshots carries the field (the null is
tolerated). Phase 2 (open, test sha): `status.merge_commit_sha` equals the test sha. Phase 3 (merged):
`merged` true, `merged_at` set, `merge_commit_sha` equals the merge sha. 0 PATCH requests in all three
phases, so the field is status-only. Two harness lines (phase-1 absence and `merged_at` value) read a
pretty-printed capture wrongly with `tail -n 1`; read again with `jq -s` from the same capture they
give the values above.

## 2026-11-30 — oasgen-provider 1.5.2: an unanswerable kind no longer escalates when its credential cannot be read

Measured on kind with chart main (c1853f7, kinds `Issue`, `Milestone` and `Label`), a fake base URL
(`https://github.invalid`) and no real token; the harness is outside the repo. The same harness ran on
oasgen-provider 1.5.1 twice (12:36Z and 12:53Z) and on 1.5.2 once (14:36Z). Each run had three CRs,
each applied with `krateo.io/external-create-pending` backdated 20 minutes:
- `Milestone`, credential unreadable: its `MilestoneConfiguration` `tokenRef` names a Secret in a
  namespace that does not exist, so no read Role can exist and the controller gets a real Forbidden
  (`secrets "locked" is forbidden`). The CR declares `configurationRef` and the Configuration declares
  `tokenRef`; both were asserted before the run.
- `Issue`, credential readable (control): applied only after `kubectl auth can-i` answered yes for its
  service account.
- `Label` (positive control, answerable): GitHub unreachable, so it must escalate.

Results.
- 1.5.1 (both runs, 25/25 expectations each): `Milestone` showed `CreateOutcomeUnresolved` from the first
  pass, with exactly 1 "create outcome escalated" log line and 1 Warning event. After delete it showed
  `DeletionWaitsOnCreateOutcome` (1 log line, 1 Warning event) and was still present with its finalizer
  after 300 s. `Issue` showed `CreateOutcomeUnknown` "and never will" on all 33 snapshots, never
  escalated, and was deleted at 0 s with exactly 1 `ExternalResourceKeptExistenceUnanswerable` event.
  `Label` escalated, then waited, with the delete held.
- 1.5.2 (25/25 expectations): `Milestone` showed `CreateOutcomeUnknown` "and never will" on all 33
  snapshots, with 0 escalation log lines and 0 `CreateOutcomeUnresolved` or
  `DeletionWaitsOnCreateOutcome` events; it was deleted at 0 s with exactly 1
  `ExternalResourceKeptExistenceUnanswerable` event. The Forbidden still occurred (it appears inside the
  "and never will" message, 40 times in the captures), so 1.5.2 still reads the credential and now
  classifies the failure correctly. `Issue` and `Label` were identical to 1.5.1.
- The running pods' imageIDs matched the published 1.5.2 index digests (oasgen-provider
  `sha256:96c7c219…`, rest-dynamic-controller `sha256:d007758f…`).

This is oasgen-provider#1019, fixed in 1.5.2. Anyone asserting event counts for these kinds with an
unreadable credential should expect one Warning event and one log line fewer from 1.5.2.

## 2026-11-30 — Collaborator and UserRepository match case-insensitively (oasgen-provider 1.5.0)

`identifierComparison: caseFold` is set on the findby verb of `Collaborator` (`login`) and
`UserRepository` (`name`). `PullRequest` (`head`, `base`) stays `exact`.

**Why these two.** Read-only GETs, 2026-11-30: `GET /users/OcToCaT` returns login `octocat`;
`GET /repos/KRATEO-BLUEPRINTS/GitHub-Provider-KOG` answers 200 with name `github-provider-kog`. Branch
names are case-sensitive: `GET .../branches/MAIN` and `.../git/ref/heads/MAIN` answer 404, and the pull
filters match exactly (`head=` with an upper-cased ref 0 results, `base=MAIN` 0, `base=main` 5).
Write probe on a throwaway private repository (since deleted, 404 confirmed), from an org-admin
member account: `PUT .../collaborators/<an org member's login in mixed case>` 204 and the direct list then shows the canonical lowercase login; a second
PUT with `push` 204 (the role change was not observable, as that account is an org admin and read
`admin` throughout); a `GET` on that path 204; `DELETE` 204 and the list empty. So GitHub
resolves a mixed-case login on the write paths.

**Semantics.** oasgen 1.5.0 compares the declared identifier paths with `strings.EqualFold` in the findby
match and also in drift comparison. Its 1.5.0 CRD description says "never drift detection", which is
wrong and is fixed in 1.5.1 (oasgen-provider#1021). `UserRepository` addresses get,
update and delete by `status.name` because of its explicit `requestFieldMapping` entries (spec is applied
to path parameters first), so its writes use GitHub's spelling. `Collaborator` has no such mapping, so its
CR spelling travels in PUT and DELETE, which GitHub accepts.

**Kind test**, fake GitHub, fake token, kind `kog-casefold`; harness outside the repo. CRs: `UserRepository`
`Kog-Probe` and `Collaborator` `OcToCaT` (fake holds `kog-probe` and `octocat`).
- oasgen 1.5.0, chart main (exact): `UserRepository` made 12 `POST /user/repos` (each 422) in 4 minutes,
  never Ready, 0 requests to `/repos/probe-owner/kog-probe`; `Collaborator` made 18 PUTs, never Ready.
- oasgen 1.5.0, helm upgrade to this change: both RestDefinitions store `caseFold`. `UserRepository` Ready
  by adoption with 0 POSTs and `status.name` `kog-probe`; `Collaborator` Ready with 0 PUTs; no PATCH. On
  delete: `DELETE /repos/probe-owner/kog-probe` and `DELETE .../collaborators/OcToCaT` (CR casing), and
  both CRs gone. One expectation failed as written: no GET of the repository was seen in the 90 s after
  Ready, because no reconcile ran in that window (the resync is longer); the get, keyed on `status.name`,
  was seen only in the delete phase (404 then DELETE 204).
- oasgen 1.4.0 with this change: `helm install` succeeds, `identifierComparison` is absent from the stored
  RestDefinitions (dropped by the API server), and behaviour equals exact: 12 POSTs, 18 PUTs, neither kind
  Ready. So the chart floor stays 0.76.0; the behaviour needs 1.5.0.

## 2026-11-30 — On 1.4.0 the 14 unanswerable kinds keep CreateOutcomeUnknown, once the credential is readable

Measured on kind with chart main (83a06bb, kinds `Issue`, `Milestone` and `Label` only) and
oasgen-provider 1.4.0. The base URL was `https://github.invalid` and the token a fake one, so
GitHub was never reachable. Each CR was applied carrying `krateo.io/external-create-pending` set
20 minutes in the past (beyond the 15-minute bound) and the controller finalizer, with no other
create-outcome annotation: the state a lost create answer leaves.
- `Label` (control: read by name, so its existence can be read once GitHub answers) showed
  `CreateOutcomeUnresolved` within 1 s. On delete it showed `DeletionWaitsOnCreateOutcome` at once
  and was still present, finalizer kept, after 5 minutes. One Warning event of each reason.
- `Issue` (one of the 14 `ExistenceAnswerable=False` kinds) showed `CreateOutcomeUnknown`, message
  beginning "cannot determine creation result, and never will", from the first pass and on every
  one of 33 snapshots over 8 minutes. It never showed `CreateOutcomeUnresolved` and there was no
  escalation event. On delete it was gone within 10 s, with one
  `ExternalResourceKeptExistenceUnanswerable` Warning event, which says the finalizer was released
  without a delete. GitHub was unreachable, so requests were not observed.
- `Milestone` (also one of the 14): on the first pass the controller could not yet read the
  credential Secret (a permissions race right after install: `secrets "gh-token" is forbidden`),
  and that pass reported `CreateOutcomeUnresolved` with one Warning event. About 3 minutes later
  the next pass read the Secret, and from then on `Milestone` showed `CreateOutcomeUnknown` with
  the "never will" message for the rest of the 8 minutes. On delete it was released like `Issue`,
  with the same event.

For the 14 kinds the "never" answer is reached only once the controller has read the
Configuration's credential. While it cannot (Secret missing or not readable), the CR reports
`CreateOutcomeUnresolved` like any other stuck create, and returns to `CreateOutcomeUnknown` on
the first pass that reads it. A delete during that window was not measured; by the controller
source it would wait (`DeletionWaitsOnCreateOutcome`) instead of being released.

## 2026-11-30 — oasgen-provider 1.4.0 checked; a blocked delete now reports why

Main (83a06bb) passes all three layers on oasgen-provider 1.4.0 (tag ca6f903, with
rest-dynamic-controller on unstructured-runtime v1.38.1). The generated CRDs are the same as on
1.3.0 (0 whole-object differences), all 32 RestDefinitions are admitted, and on kind all 32 RDs
are `Ready` with all 32 controllers `Available`. The 5 render warnings are unchanged from 1.3.0:
3 `ResponseHasNoProperties` (ActionsVariableOrg, ActionsVariableRepo, EnvironmentVariable) and 2
`TypeMismatch` on RepoContent's `content`. `ExistenceAnswerable` is unchanged: `False` on the same
14 kinds, `True` on 18. This is expected, since 1.4.0 changes only rest-dynamic-controller;
oasgen-provider and the chart templates have no changes. The update-prune census is unchanged too:
of 27 kinds with an update verb, only `RepoWebhook` and `OrgWebhook` lose `config.secret`, which
this chart maps back explicitly from 0.16.2.

**The stuck-create test.** A `PullRequest` whose create got no HTTP response, on a fake GitHub API
on kind (oasgen-provider#901, #140). On 1.3.0 the CR stayed at `Ready=False/CreateOutcomeUnknown`
through a blocked delete. On 1.4.0:
- It read `CreateOutcomeUnknown` within 15 s, then `CreateOutcomeUnresolved` when the
  create-pending marker was 16m51s old. The default bound is 15 minutes; the check happens on the
  next resync after that. That came with one Warning event and one controller log line.
- When the CR was deleted it read `DeletionWaitsOnCreateOutcome` within a second, again with one
  Warning event and one log line. The delete stayed blocked for the full 300 s probe with the
  finalizer kept, as it should: whether the pull request exists is still unknown.
- The control CR, whose create did reach the fake, adopted the pull request and deleted in 0.1 s,
  with no escalation.
- Both new event messages fit the apiserver's 1024-byte limit as built (1024 bytes each, no
  truncation marker, no clamp warning in the log).

The 15-minute bound is not a chart key. It can be set through oasgen-provider's `rdc.env` map as
`REST_CONTROLLER_CREATE_OUTCOME_UNRESOLVED_AFTER` (a Go duration such as `30m`). An unparseable
value silently falls back to 15 minutes; the controller's `Starting.` log line shows the configured
value (0 when unset) and the escalation log line shows the bound in force.

## 2026-11-29 — oasgen-provider 1.2.0 and 1.3.0 checked; the findby kinds do not declare authoritative absence

Main passes all three layers on 1.2.0 and on 1.3.0. The generated CRDs are the same as on 1.1.0
(0 whole-object differences, the control present), all 32 RestDefinitions are admitted with the
negative control refused, and on kind all 32 RDs are `Ready` with all 32 controllers `Available`,
on rest-dynamic-controller 1.2.0 and 1.3.0 respectively. The RestDefinition conditions are
identical to 1.1.0.

From 1.2.0 each of the 5 render warnings carries a code. `PropertyMismatch` is on
ActionsVariableOrg, ActionsVariableRepo and EnvironmentVariable, at the root of the create
response, which GitHub declares as an empty object; `TypeMismatch` is on RepoContent's `content`,
twice. In 1.3.0 the first three become `ResponseHasNoProperties` (oasgen-provider#1000), with the
message text unchanged, so a check can tell this harmless shape from a real mismatch. The
update-prune census is unchanged on both versions: of 27 kinds with an update verb, only
`RepoWebhook` and `OrgWebhook` lose `config.secret`, which this chart maps back explicitly from
0.16.2.

**Authoritative absence.** 1.2.0 adds the optional RestDefinition block
`spec.resource.absenceIsAuthoritative`. With it, a findby kind declares that a successful lookup
matching nothing means the object is absent, so a CR stuck after a lost create can be deleted
after a declared window. This chart declares it on none of its three findby kinds, because each
can stop matching an object that still exists. Measured on 2026-11-29 with direct GitHub API calls
on throwaway private repositories, deleted afterwards (404 confirmed), using each kind's findby
request copied exactly:
- **PullRequest:** after its base was changed, the lookup on (head, old base) found nothing on 13
  checks over 60 s, while the PR still existed; looking up the new base found it. After the PR was
  closed, the open-only lookup found nothing on 13 checks, while a lookup of closed PRs found it.
- **UserRepository:** after a rename, the lookup on the old name found nothing on 13 checks over
  65 s, while the new name was listed from 1.7 s after the rename; renaming back restored the
  match. A direct GET on the old name is redirected by GitHub to the renamed repository, so the
  get verb follows a rename and the findby does not. Transfer to another owner was not measured.
- **Collaborator:** not measured. A PUT for a user outside the organization answers 201 with an
  invitation, and an invitation is not in the `affiliation=direct` list the findby reads.

In this run GitHub listed a newly created repository on the first lookup, within 1 s of the
create. That is a single sample, not a bound.

**The stuck-CR test, unchanged.** On 1.2.0 and 1.3.0, with the same fake GitHub API as the
2026-11-28 measurement, the `PullRequest` whose pull request was never created still stops at
`CreateOutcomeUnknown` within 16 s and stays there, and its `kubectl delete` still does not
complete within 300 s. The one whose pull request existed is adopted, and its delete takes 0.2 s.
The stuck CR's `CannotInitializeManagedResource` events are 979 bytes, none rejected and none
truncated.

## 2026-12-07 — docs: what a lost status write does per kind (oasgen-provider 1.10.0 warning)

oasgen-provider 1.10.0 adds the generation warning `ObserveAddressedByCreatePopulatedStatus`.
Main (3c07846) rendered with 1.9.0 and with 1.10.0: the CRDs are identical (64 of 64) and findings
go from 7 to 22, all 15 new ones of this code. The full validation suite on kind passed with chart
0.22.1. The warning concerns a create that succeeded at GitHub followed by a lost status write, which
is not the `CreateOutcomeUnknown` window the per-release measurements cover (#194). Decisions:

- `Repository` is a false positive, fixed upstream in 1.11.0 (oasgen-provider#1198).
- `Autolink`, `RepoRuleset` and `Milestone` get a `findby` on a spec key, planned (drafts #195 to
  #197) and waiting on oasgen-provider 1.12.0, whose per-verb match keys (#1201) avoid migrating
  the immutable `identifiers`. Measured today: a closed milestone also blocks its title (422).
- `DeploymentBranchPolicy` gets no lookup. Measured today on a throwaway repository, a branch and a
  tag policy can share a name, and a repeated create returns the existing policy, so the warning
  is a known false alarm.
- `CodeSecurityConfig` is blocked on Link-header pagination (oasgen-provider#1200); a
  first-page-only lookup was rejected on purpose.
- `Issue`, `RepoDeployment` and a draft `Release` can duplicate; `DeployKey`, `OrgRuleset`,
  `RunnerGroup` and `Team` are unmeasured.

The usage guide now has a per-kind table.

## 2026-11-29 — oasgen-provider 1.1.0 checked against this chart

Main passes all three layers on 1.1.0, and nothing differs from 1.0.1: the same 32 generated CRDs
and 32 Configuration CRDs (0 whole-object differences, the control present), all 32 RestDefinitions
admitted with the negative control refused, and on kind all 32 `Ready` with all 32 controllers
`Available` on rest-dynamic-controller 1.1.0. The `oasgen-provider-crds` chart renders the same
RestDefinition CRD as 1.0.1. The census of the update prune (oasgen-provider's `prune-census`, run
against the CRDs 1.1.0 generates) is unchanged: of 27 kinds with an update verb (16 `PATCH`, 11
`PUT`), only `RepoWebhook` and `OrgWebhook` lose a field, `config.secret`, which this chart sends
through its explicit mapping from 0.16.2. 1.1.0 does not carry the fix for a CR stuck after a lost
create (oasgen-provider#901). It does shorten the error behind the stuck CR's
`CannotInitializeManagedResource` Warning event (oasgen-provider#967): with the same fake GitHub API
as the 2026-11-28 measurement, the stuck `PullRequest` now shows that event on each check, 979 bytes
and no longer rejected by the Kubernetes API, where on 1.0.0 every one was rejected. The CR is still
stuck and its `kubectl delete` still did not complete within 300 s; the CR whose pull request
existed was adopted and deleted in 0.2 s, as before.

## 2026-11-28 — Webhook secrets are sent on update through an explicit mapping (oasgen-provider 1.0.1)

oasgen-provider 1.0.1 (#963) prunes an update request body against the update operation's schema.
`RepoWebhook` and `OrgWebhook` leave `config.secret` out of their PATCH schema on purpose: GitHub
masks the secret as `********` on read, so comparing it would report drift that can never settle.
Until 1.0.0 the secret was still sent, because the whole `config` map went with the update. From
1.0.1 it is pruned, and GitHub replaces a hook's `config` wholesale, so every spec edit cleared
the HMAC secret. A census of all 32 kinds with oasgen-provider's `prune-census` (#969), run
against the CRDs 1.0.1 generates from this chart, found these two the only kinds affected: 27
kinds have an update verb, and 25 of them lose nothing. oasgen-provider has retracted 1.0.1 for
this (#971). Both kinds now map `config.secret` from `spec.config.secret` explicitly on the update
verb; oasgen applies explicit mappings after the prune, and a mapping whose source is absent
writes nothing, so a hook without a secret stays expressible.

Measured on kind the same evening with a throwaway private repository in krateo-blueprints,
deleted afterwards (404 confirmed). Each arm created a `RepoWebhook` through the controller, pinged
it, changed its `events` through the CR (so the controller sent a PATCH), and pinged it again; the
evidence is the `X-Hub-Signature-256` GitHub recorded on each ping, checked against the secret.
On 1.0.0 with the previous chart the hook stayed signed with its secret after the edit. On 1.0.1
with the previous chart it was unsigned after the edit, and GitHub's own read of the hook showed
no secret. On 1.0.1 with this change it stayed signed with the same secret. With no secret in the
CR it was unsigned before and after, and the CR reported `Synced=True` with no controller error.
`OrgWebhook` takes the same mapping but was not measured, because the test is limited to
repository-level writes.

## 2026-11-28 — A `PullRequest` stuck after a lost create, measured on oasgen-provider 1.0.0

oasgen-provider#901 (a CR whose create got no answer can stay stuck) is scheduled for 1.1.0, and
this run records its behaviour before the fix. Local kind cluster, oasgen-provider 1.0.0, this
chart from `47f520c` with `kinds: [PullRequest]` and `githubBaseUrl` pointed at a fake GitHub
API in the cluster. No real GitHub and no real token. The fake's pull-request list answered
normally, and it read each create and closed the connection without replying, which the
controller treats as an unknown outcome. When the fake created nothing, the CR reached
`CreateOutcomeUnknown` 16 s after its one create and stayed there for 32 minutes, 26 of them
with the fake answering normally; it sent no second create, and `kubectl delete` had not
completed after 300 s, with the finalizer and the pending annotation still on the CR. When the
fake stored the pull request before dropping the answer, the next existence check found it and
the CR was `Ready=True` 15 s after the create, with no second create, and it deleted in 0.3 s.
Kubernetes rejected the stuck CR's `CannotInitializeManagedResource` Warning event as longer
than 1024 characters (1044), so the only Warning it showed was the create's own
`CannotCreateExternalResource` (oasgen-provider#967). docs/usage.md now says so under "A CR
stuck after an unknown create". A first run the same afternoon is not counted: the fake stopped
answering 20 minutes in, so its later states and its delete results measured the fake, not the
controller.

## 2026-11-28 — oasgen-provider 1.0.0 checked against this chart, and #919 re-measured on it

Main at `fb07990` passes all three layers on 1.0.0, and nothing differs from 0.99.0: the same 32
generated CRDs and 32 Configuration CRDs, all 32 RestDefinitions admitted (the negative control
refused), and on kind all 32 `Ready` with all 32 controllers `Available` on rest-dynamic-controller
1.0.0. Despite the version number, 1.0.0 changes no CRD, chart, values or schema file and keeps the
same kubeVersion floor. It moves rest-dynamic-controller to unstructured-runtime v1.35.1, which adds a
Debug log line when the #919 confirm finds the resource still absent (the retry that follows is
unchanged), and it makes the REST client return an error instead of panicking if called without its
request configuration (oasgen-provider#959). The published 1.0.0 controller binary contains a string
from each of the two changes and the 0.99.0 binary contains neither, while a control string is
present in both.

The #919 test was run again with 0.99.0 as the reference and 1.0.0 under test, the same way as
before (local kind, throwaway public repositories in krateo-blueprints, deleted afterwards with 404
confirmed). On 1.0.0 the sequence matched the 0.99.0 run earlier the same day: one refused
`POST .../labels` (`404`), a confirm `GET .../labels/l919` answered `200`, the "adopting it instead
of creating again" line, and no further `POST`; 1 `POST` and 3 `GET`s of the label in the whole log,
one label on GitHub, the CR `Ready`. The script's count comparison still reported a difference,
because the 0.99.0 reference arm took a different path. There, GitHub's rename of the staging
repository took about 1.9 s instead of about 0.9 s. The controller's confirm ran while the rename was
in progress and was answered `404`, so it retried as designed. That `POST` was answered `422`
(already exists) because the rename had landed in between, and the next confirm was answered `200`
and adopted. That arm sent 2 `POST`s, both refused, and still left exactly one label and the CR
`Ready`. This is the gap between a confirm and the `POST` after it, which a confirm cannot close:
it can only see what exists when it runs. When the resource appears inside that gap, the cost is
one more refused `POST`, not a duplicate, on kinds whose names GitHub keeps unique. The #919 fix is
unchanged in 1.0.0. The transport-error strand (#901) stays open.

## 2026-11-28 — oasgen-provider 0.99.0 checked against this chart, and #919 re-measured on it

Main at `0800efc` passes all three layers on 0.99.0, and nothing differs from 0.98.0. The 32
generated CRDs and 32 Configuration CRDs are identical, with 0 whole-object differences, errors 0
and warnings 5 on both versions, and the control field (`spec.description` `maxLength` 7) present
on both. The 0.99.0 crds chart admits all 32 RestDefinitions and refuses the negative control (a
`method` of type integer). On kind all 32 RestDefinitions are `Ready` and all 32 controllers
`Available` on rest-dynamic-controller 0.99.0, and the RestDefinition conditions match 0.98.0's on
every kind (`ExistenceAnswerable` `False` on 14, `True` on 18, `Synced` `True` on 32). The
`oasgen-provider-crds` chart renders the same RestDefinition CRD as 0.98.0, with 0 differing leaves
(rendered with `--kube-version 1.36.4`; the render holds 80 validation rules, so it is not empty).
The release moves rest-dynamic-controller to unstructured-runtime v1.35.0, which adds a hint that
lets a controller re-check a resource sooner (oasgen-provider#648). The published 0.99.0 controller
binary contains a string from that change and the 0.98.0 binary does not, while a control string
is present in both, so the change is in the image and not only in the tag.

The #919 test from the entry below was run again with 0.98.0 as the reference and 0.99.0 under
test, the same way (local kind, throwaway public repositories in krateo-blueprints, deleted
afterwards with 404 confirmed). Both versions behaved the same: the first `POST .../labels` refused
with `404`, the staging repository renamed onto the CR's repository, a confirm
`GET .../labels/l919` answered `200` about 1.2 s later, the "adopting it instead of creating
again" line, and no further `POST` through the next resync. Each version sent 1 `POST` and 3
`GET`s of the label in the whole log, with no redirect line and no 3xx responses; each left
exactly one label on GitHub and the CR `Ready`. As in the first run, the script's conservative
verdict was "inconclusive" for both, because the confirm `GET` came after GitHub applied the rename
but before the rename call returned; the `200` shows the label existed then, so both read as a
pass. The #919 fix is unchanged in 0.99.0. The transport-error strand (#901) stays open.

## 2026-11-28 — oasgen-provider#919 measured live on the Label kind

Measured 2026-11-28 on a local kind cluster against two throwaway public repositories in
krateo-blueprints, deleted afterwards (404 confirmed). The `Label` kind is used because its
RestDefinition declares `get` on `/repos/{owner}/{repo}/labels/{name}`, so the existence check can
answer by name. The `Label` CR targets a repository that does not exist yet, so the first create
(`POST .../labels`) is refused with `404`, which oasgen classifies as not committed. Right after
that refusal, a staging repository that already holds the label is renamed onto the CR's
repository name, so the repository and the label appear at the same moment. The rename is needed
because GitHub creates a new repository's default labels asynchronously: a first attempt (07:46Z)
let the controller's own retry create the label, `201` in both versions, so it measured nothing
about adoption.

On 0.97.0, the control, 1 `POST` was refused with `404`, then 5 retries followed, every one a
`POST` answered `422` (already exists), with no `GET` between them. The CR became Ready at the
next resync's observe. On 0.98.0 the controller first issues `GET .../labels/l919` before each
retry; in the first attempt that GET ran before every retry, and in this one the first confirm was
answered `200`. The controller logged "Create was refused, but the external resource now exists;
adopting it instead of creating again" and stamped `krateo.io/external-create-succeeded`. It sent
no further `POST`: 1 `POST` in the whole log, Ready `True`, exactly one label on GitHub. The
controller's redirect path did not fire: no "method-rewriting redirect" line and no 3xx responses.

The test script's own automatic verdict for 0.98.0 was "inconclusive": it refuses to decide on a
request within 0.5 s of the rename, and the confirm `GET` came after GitHub applied the rename but
before the rename call returned. The `GET`'s `200` itself shows the label existed at that moment, so
the result is read as a pass. oasgen-provider#919 (a refused create retried without looking again)
is therefore fixed in 0.98.0 for a resource that appears before the retry, on kinds whose existence
check can answer. The two runs do not cover a vendor creating its own default object after the
controller's create succeeded; a confirm cannot prevent that, because it can only see what already
exists. For the 14 kinds with `ExistenceAnswerable=False` the confirm cannot answer, so the fix
falls back to the old retry by design. #919's case is a resource that appears by another route
between the refusal and the retry, and none of those 14 is created by GitHub on its own when its
parent appears, so a duplicate is not expected there (from reading the API, not measured). The
transport-error strand (#901) stays open.

## 2026-11-28 — oasgen-provider 0.98.0 checked against this chart

Main at `34ad5e9` passes all three layers on 0.98.0, and nothing differs from 0.97.0. The 32
generated CRDs and 32 Configuration CRDs are identical, with 0 whole-object differences, errors 0
and warnings 5 on both versions, and the control field (`spec.description` `maxLength` 7) present
on both. The 0.98.0 crds chart admits all 32 RestDefinitions and refuses the negative control (a
`method` of type integer). On kind all 32 RestDefinitions are `Ready` and all 32 controllers
`Available` on rest-dynamic-controller 0.98.0, and the RestDefinition conditions match 0.97.0's on
every kind (`ExistenceAnswerable` `False` on 14, `True` on 18, `Synced` `True` on 32). The
`oasgen-provider-crds` chart differs from 0.97.0 in one leaf only, the description of the
RestDefinition's `spec.resource.excludedSpecFields` (oasgen-provider#946); no type, required, enum,
default or `x-kubernetes-*` key changed (rendered with `--kube-version 1.36.4`, as the chart
declares kubeVersion >=1.36.0). The release moves rest-dynamic-controller to unstructured-runtime
v1.34.0 (#945), which includes unstructured-runtime#130: after a create the vendor refused as
not-committed, the controller confirms the resource is absent before retrying and adopts it if it
now exists. This is the fix for oasgen-provider#919. The transport-error strand (#901) stays open.
The live check of #919 on the `Label` kind is the next entry above.

## 2026-11-28 — One commit for the shared `.github` repo, and Dependabot groups per shared repo

The four `krateo-platformops/.github` workflows this repository calls (`lint-docs`,
`release-notes`, `security`, `release-oci`) now all sit at one commit, 2.2.0
(`705b79c`). Before, three were at 1.0.1 and `release-oci` at 2.1.0: a shared repository pinned
at two commits is how a shared internal script ends up called at two versions. In the 1.0.1 to
2.2.0 compare `lint-docs` and `release-notes` are unchanged and `security` has benign changes
(gitleaks allowlist comments and a fixture path, a govulncheck memory limit and timeout, a helm
v3.19.0 pin); the only script changes are `*_test.py` files. `release-oci` 2.1.0 to 2.2.0 was
read separately and is benign. This covers our direct pins only: our direct `krateo-blueprints/charts` pins stay at 1.13.2, while `release-oci` makes its own transitive calls into `krateo-blueprints/charts` that are pinned inside it (`0ef7c10 # 1.9.3` at 2.1.0, `db05838 # 1.11.0` at 2.2.0), so after this change `krateo-blueprints/charts` still runs at two commits in our CI, 1.13.2 directly and 1.11.0 through `release-oci`, which is `release-oci`'s choice and outside this repository's control.

`.github/dependabot.yml` now has two groups, `krateo-platformops/.github/*` and
`krateo-blueprints/charts/*`, so each shared repository moves in a single pull request. Dependabot
names a reusable workflow `owner/repo/.github/workflows/file`, and its group wildcard matches `/`;
the evidence is in the file. This change was rehearsed with a manual `release-oci` dry run on its
branch before merging.

## 2026-11-25 — oasgen-provider 0.97.0 checked against this chart

Main at `e301d03` passes all three layers on 0.97.0, and nothing differs from 0.96.0. The 32
generated CRDs and 32 Configuration CRDs are identical, all 32 RestDefinitions are admitted, a
token-free install brings all 32 controllers to `Available`, and the RestDefinition conditions
match 0.96.0's on every kind. The release makes the oasgen-provider manager log at debug level
only when `OASGEN_PROVIDER_DEBUG` is `"true"` (oasgen-provider#943); the generated controllers'
logging is unchanged. It also rewords the condition message on a kind with no create verb
(#942).

## 2026-11-25 — oasgen-provider 0.96.0 checked against this chart

Main at `9fb9666` passes all three layers on 0.96.0, and nothing differs from 0.95.0. The 32
generated CRDs and 32 Configuration CRDs are identical, all 32 RestDefinitions are admitted, a
token-free install brings all 32 controllers to `Available`, and the RestDefinition conditions
match 0.95.0's on every kind. The release refuses `statusSchema` at admission on the three
write ApiRefs (oasgen-provider#925). This chart declares no ApiRef, so nothing here relies on the
change.

## 2026-11-25 — `orphan` wins over `observe-delete` from oasgen-provider 0.85.2, measured live

The usage guide warned that `krateo.io/management-policy: observe-delete` deletes the GitHub
object even when `krateo.io/deletion-policy: orphan` is set. That held only before
oasgen-provider 0.85.2. Up to unstructured-runtime v1.28.1, which oasgen pinned through 0.85.1,
`ShouldDelete` returned true for `observe-delete` whatever the deletion policy said. From v1.30.0,
which oasgen first pinned in 0.85.2, the controller's delete path asks plumbing's
`managementpolicy`, and it withholds the delete whenever `orphan` is set.

Measured on kind with this chart's `main` (`1859540`) and `kinds=Repository`, one throwaway public
repository per arm in krateo-blueprints, both deleted afterwards (404 confirmed). Each arm created
the repository with no annotations, set both annotations, then deleted the CR:

| oasgen | requests to delete the repository | CR | repository afterwards |
|---|---|---|---|
| 0.84.0 (control, unstructured-runtime v1.27.1) | 1 `DELETE` | gone | deleted (404) |
| 0.94.0 (unstructured-runtime v1.32.2) | 0 | gone | still there (200) |

The control runs 0.84.0 because oasgen-provider retracted 0.85.0 and 0.85.1: their generated
controller Deployment cannot be created. The source was read at v1.28.1, v1.30.0 and v1.32.2, and
measured at the two ends. The supported floor is 0.76.0, so the guide keeps the warning for
versions before 0.85.2.

oasgen-provider 0.95.0 (provider-runtime v1.21.1) is the same change for a RestDefinition's own
generated CRD. This chart's RestDefinitions carry neither annotation, so it cannot affect them.
0.95.0 passed the three checks against this chart on the same day: no render difference from
0.94.0, all 32 RestDefinitions admitted, 32/32 controllers `Available` on a token-free install,
and the same conditions on every kind.

## 2026-11-25 — Code-coverage fractions settle from oasgen-provider 0.94.0, measured live

oasgen-provider 0.94.0 fixes #927 (#933): the copy made before the drift comparison now keeps a
fraction as a fraction. Measured the same day on kind with this chart's `main` (`1245ce9`),
`kinds=RepoRuleset`, against a throwaway public repository in krateo-blueprints, since deleted
(404 confirmed). Predictions were written before the run:

| arm | oasgen | CR | result |
|---|---|---|---|
| bug | 0.93.0 | `minimum_coverage: 80.5`, `max_coverage_drop: 0.5` | 1 create, 4 updates, then `Ready=False/DriftNotConverging` after 5 identical reports on `rules[0].parameters.max_coverage_drop` |
| control | 0.93.0 | 80 and 1 | 1 create, 0 updates, `Ready=True` |
| fix | 0.94.0 | a fresh CR with 80.5 and 0.5 | 1 create, `Ready=True`, 0 updates in an 11-minute window that held 3 reads (one per 3-minute resync); GitHub stores 80.5 and 0.5 |

The control shows the run could see a ruleset settle, and the reads show the fixed one was
reconciled while it stayed quiet. The CR that latched on 0.93.0 recovered on its own after the
upgrade: `Ready=True`, 0 updates. The drift message names only `max_coverage_drop` (its 0.5
compared as 0) because the comparison stops at the first difference in key order;
`minimum_coverage` (80.5 compared as 80) would have differed too, by the same code, but the
message cannot show it.

## 2026-11-25 — Code-coverage thresholds: whole percentages only, after all

The 2026-11-24 entries said a fractional threshold such as 80.5 can be declared from
oasgen-provider 0.92.0. The CRD does accept it, but the controller cannot settle it.
oasgen-provider#927: when `compareScope` is `updatable` or `identifiersAndStatus`, the controller
copies the declared fields before comparing them with GitHub's, and that copy turns every
floating-point value into an integer. `RepoRuleset` compares under `updatable`, so a declared
`minimum_coverage: 80.5` is compared as 80 against GitHub's 80.5 and reported as drift on every
reconcile. Whole numbers are unaffected. Read in the 0.93.0 source (`deepcopy.DeepCopyJSONValue`,
called by `projectSpecFields`), on top of oasgen-provider's measurement of the copy. Not run
against GitHub.

It reaches only these two fields: across the 32 API descriptions, `minimum_coverage` and
`max_coverage_drop` are the only `number`-typed fields in any request body, and no response
declares one. Our integration cluster had no `RepoRuleset` when this was found. Until #927 is fixed, declare whole
percentages.

## 2026-11-25 — Releases go through release-oci 2.1.0, and a manual run is a rehearsal

`release-oci.yaml` now calls the organisation's `release-oci` 2.1.0 (repository standard R5),
which runs the version check, the publish-token check, the GHCR push and the index publish
itself. The three jobs this repository ran beside it (`release-preflight`, `collect`,
`publish-index`) are gone, along with the `app_version` input, which neither chart uses. The
channel stays `operators` and the registry stays `oci://ghcr.io/krateo-blueprints/charts`, so
nothing changes for anyone installing. The two krateo-blueprints/charts workflows still called
directly, `pinned-uses` and `repository-standard`, move from 1.5.1 to 1.13.2: 1.5.1's R5 still
required the old shape (`release-preflight` and `publish-chart` called beside `release-oci`).

Two checks stay with this repository because the shared workflow does not make them: the commit
being released must have a successful `lint.yaml` run, and the packages built must be exactly
our two charts at the release version. The shared workflow compares the index with the set of
charts it discovered, so a chart missing from discovery would go unnoticed there.

A manual run (`workflow_dispatch`) is now a dry run unless `dry_run` is set to `false`, so a
mistyped rehearsal cannot publish. This change was rehearsed that way on its branch before it
was merged.

## 2026-11-25 — oasgen-provider 0.93.0 checked against this chart

Main at `8aa511d` passes all three layers on 0.93.0, and nothing differs from 0.92.0: the 32
generated CRDs and 32 Configuration CRDs are identical, with the same 5 warnings. All 32
RestDefinitions are admitted, a token-free install brings all 32 to `Ready` and all 32 controllers
to `Available`, and the RestDefinition conditions match 0.92.0's on every kind. The release changes
the controller's drift comparison: the empty-remote guard now respects leaves the author both
declares and lists in `requirePresentFields` (oasgen-provider#926). Nothing in this chart lists
such a leaf yet. It also adds a Go type to each value it reports, but only at debug level
(oasgen-provider#928). No CR was reconciled against GitHub on 0.93.0.

## 2026-11-25 — Merging to main requires this repository's own CI checks

Until today the only rule on `main` was the organization's (a pull request, no force push, no
deletion), so a pull request could be merged before its CI had run. A repository ruleset,
`require-own-ci-checks`, now requires the eight checks defined in this repository's workflows to
pass, each reported by GitHub Actions: `drift-invariants`, `kinds-selectable`,
`config-chart-matches`, `status-fields-in-response`, `oas-operations`, `oas-adherence`,
`server-url` and `preflight`. None of them is path-filtered, so every pull request runs all eight.

Checks that come from shared workflows (`lint-docs`, `pinned-uses`, `repository-standard`,
`security / *`) still run on every pull request but are not required: a version bump of a shared
workflow can rename one of its jobs, and a required check that no longer exists would leave every
pull request waiting. They are still read before merging. The branch need not be up to date with
`main`.

## 2026-11-24 — oasgen-provider 0.92.0 checked against this chart

Main at `ad047cd` passes all three layers on 0.92.0. Exactly one generated CRD differs from
0.91.1: `reporulesets`, whose `minimum_coverage` and `max_coverage_drop` are now `number`, so a
threshold such as 80.5 can be declared (oasgen-provider#921). Every other CRD and Configuration CRD
is identical, with the same 5 warnings. All 32 RestDefinitions are admitted, a token-free install
brings all 32 to `Ready` and all 32 controllers to `Available`, and the conditions match 0.91.1's
on every RestDefinition. No CR was reconciled against GitHub on 0.92.0.

Before the release, on kind with Kubernetes 1.36.4: a `RepoRuleset` stored with 80 under the
`integer` CRD survives the change to `number` and stays writable. Going back the other way, an
object storing 80.5 under the older CRD still accepts writes that leave the fraction as it is,
including edits elsewhere in `rules`, and can be deleted; creating one with a fraction, or changing
the fraction, is refused until the value is whole. That relies on the API server's validation
ratcheting and was measured on that one version.

## 2026-11-24 — Code-coverage thresholds: GitHub takes fractions, our CRD does not

`RepoRuleset`'s `code_coverage` rule has two fields GitHub types `number`, and oasgen-provider
renders both as `integer` (measured on 0.91.1), so a threshold such as 80.5 cannot be declared.
Whether GitHub itself takes fractions was not known. On a throwaway repository, since deleted, it
accepted `minimum_coverage: 80.5` with `max_coverage_drop: 0.5` and returned both unchanged; whole
numbers came back as integers. Reported on oasgen-provider#921. The shipped documents already say
`number`, so this chart needs no change once that is fixed. They are the only two `number` fields
in its 32 documents.

## 2026-11-24 — Deleting a CR whose create outcome is unknown, and what the message says now

The stuck-create runbook in [usage](./usage.md) quoted a message oasgen-provider changed in 0.83.0
and again in 0.86.0 and 0.91.1, and left deleting such a CR unmeasured. On kind, without GitHub
access, an `Issue` and a `Milestone` in that state were gone within 60 s of a delete on 0.91.1 and
still there after 5 minutes on 0.85.2; a `Label`, whose existence can be read, waited on both.
From 0.86.0 deleting one of the 14 kinds whose existence can never be read keeps whatever the
create made on GitHub. The message those kinds show says to verify and then remove the annotation
without saying what to do when the object exists; that was reported upstream.

## 2026-11-23 — oasgen-provider 0.91.1 checked against this chart

Main at `cf8377d` passes all three layers on 0.91.1. Its CRDs are byte-identical to 0.90.0's,
all 32 RestDefinitions are admitted, and a token-free install brings all 32 to `Ready` and all
32 generated controllers to `Available`. On every RestDefinition the conditions match the
0.90.0 install, which was taken at `671b5b1`.

0.91.0 published its two images and none of its charts, and is retracted upstream: do not pin it.

This is a regression check. 0.91.x adds two opt-in fields, `requirePresentFields`
(oasgen-provider#903, #911) and `observeApiRef.statusSchema` (#905), and no RestDefinition here
uses either. What reaches this chart is wording: the error for a body that is not JSON now names
the `Content-Type` the server sent (#895), and the remedy on a pending create says what removing
the `external-create-pending` annotation does (#904), though not on the 14 kinds whose existence
can never be read. No CR was reconciled against GitHub on 0.91.1.

## 2026-11-23 — BranchProtection: empty bypass lists settle, and what empty values mean

A CR that set `required_pull_request_reviews.bypass_pull_request_allowances` to empty `users`,
`teams` and `apps`, which these docs gave as the way to clear it, could not settle. GitHub drops
the object when it is set to empty lists, the `get` transform turned the missing object into
`null`, and `null` never equals three empty lists. The transform now reports three empty lists
when the object is missing. `dismissal_restrictions` and `restrictions` still become `null`:
GitHub returns their empty lists, and there "nobody" and "no restriction" are different states.

Measured on kind with oasgen-provider 0.90.0 and a throwaway repository, against a control CR with
the same spec and no bypass field:

| | before | after |
|---|---|---|
| updates after the create | 4, then none | 0 over 3 resyncs |
| `Ready` | `False`, `DriftNotConverging` | `True` |
| required approvals changed on GitHub | not corrected in 2 resyncs (the control was, at its next one) | corrected |
| a bypass user added on GitHub | not tested | removed |

The correction to the 2026-11-03 entry below: empty lists do **not** clear `dismissal_restrictions`.
They leave the restriction on with nobody allowed; `{}` turns it off. [api](./api.md) has the table.

## 2026-11-22 — oasgen-provider 0.90.0 checked, and live on our integration cluster

Main at `671b5b1` passes all three layers on 0.90.0. Its CRDs are byte-identical to 0.89.0's,
all 32 RestDefinitions are admitted, and a token-free install brings all 32 to `Ready` and all
32 generated controllers to `Available`, with conditions identical to the 0.89.0 install.

0.90.0 makes the generated controller send an `Accept` header taken from the operation's
declared 2xx media type, where it sent none before (oasgen-provider#892). In this chart all 123
verbs declare either `application/json` (87) or a 204 with no body (36), so every request now
carries `Accept: application/json`, which GitHub accepts. `TeamRepo`'s `get` keeps its own
`Accept: application/vnd.github.v3.repository+json`, which a verb header still overrides.
Without it GitHub answers 204 and the permission cannot be read.

The installer rolled our integration cluster from 0.80.0 to 0.90.0 in tag 0.3.700, with nothing else in the roll.
The read-only comparison of the 32 controllers before and after found no failures: every
controller redeployed on 0.90.0 with `-lease-name` and its own Lease, all 32 RestDefinitions
stayed `Ready` with unchanged definitions, and the 19 `PullRequest` CRs kept their uid and
number. Each controller got two new ReplicaSets. The second is oasgen's conditional restart
(`kubectl.kubernetes.io/restartedAt`), and no controller got a third.

## 2026-11-22 — oasgen-provider 0.89.0 checked against this chart

Main at `671b5b1` passes all three layers on 0.89.0. Its CRDs are byte-identical to 0.88.0's,
all 32 RestDefinitions are admitted, and a token-free install brings all 32 to `Ready` and all
32 generated controllers to `Available`. On every RestDefinition the conditions match the
0.88.0 install exactly.

This run is a regression check only. 0.89.0's one change (oasgen-provider#887) relaxes an
admission rule for definitions that pair `createApiRef` with an `observeApiRef` carrying
`notFoundExpr`. None of this chart's 32 definitions uses `createApiRef`, `observeApiRef` or
`notFoundExpr`.

## 2026-11-22 — oasgen-provider 0.88.0 checked against this chart

Main at `4ed1302` passes all three layers on 0.88.0. Its CRDs are byte-identical to 0.87.0's,
all 32 RestDefinitions are admitted, and a token-free install brings all 32 to `Ready` and all
32 generated controllers to `Available`. On every RestDefinition the conditions (type, status,
reason, message) match the 0.87.0 install exactly.

This run is a regression check only. It does not test 0.88.0's one change, a stricter
`ExistenceAnswerable` rule (oasgen-provider#883). That rule changes the result only when a
`get` or `findby` path parameter has the same name as a top-level spec field that is an object
or an array. The chart has 89 such path parameters: 73 have the name of a string spec field and
16 match no spec field, so the rule had nothing to act on. A positive control confirmed the
count: when `Repository`'s `spec.name` was retyped to an object, exactly that parameter was
flagged.

## 2026-11-22 — oasgen-provider 0.87.0 checked against this chart

Main at `4d7cf3d` passes all three layers on 0.87.0. Its CRDs are byte-identical to 0.86.0's,
all 32 RestDefinitions are admitted, and a token-free install brings all 32 to `Ready` and all
32 generated controllers to `Available`.

The `Repository` false positive in `ExistenceAnswerable` is fixed (oasgen-provider#880).
Before the run the expected result was written down: exactly these 14 kinds `False` and
`Repository` `True`. The install matched it on every name.

## 2026-11-21 — oasgen-provider 0.86.0 checked against this chart

Main at `84610ed` passes all three layers on 0.86.0. Its CRDs are byte-identical to 0.85.2's,
all 32 RestDefinitions are admitted by the 0.86.0 `oasgen-provider-crds` chart, and a
token-free install brings all 32 to `Ready` and all 32 generated controllers to `Available`.

0.86.0 adds an `ExistenceAnswerable` condition on every RestDefinition. It is `False` on 15 of
this chart's 32 kinds; 14 are right and `Repository` is a false positive.
[Usage](usage.md#a-cr-stuck-after-an-unknown-create) has the table and the reason. The
controller code at 0.86.0 still checks a `Repository` by its spec name before the first create
(`builder.go` fills path parameters from the spec, then applies mappings, and skips a mapping
whose source is absent). Only the condition's rule overlooks this. The lost-response path itself
was not measured: producing it needs a server error or a timeout from GitHub.

## 2026-11-21 — oasgen-provider 0.85.2 checked against this chart

0.85.0 and 0.85.1 are retracted: each broke the Deployment that oasgen-provider generates for
every controller, so no controller could start. 0.85.2 was checked on main `463353f` at three
layers:

- **Generated CRDs:** byte-identical to 0.84.0 (32 resource and 32 Configuration CRDs, the same
  5 known warnings, the `maxLength: 7` positive control present on both).
- **Admission:** all 32 RestDefinitions pass a server-side dry run against the 0.85.2
  `oasgen-provider-crds` chart; the negative control is refused.
- **Install:** oasgen-provider 0.85.2 with the whole chart on kind, no token. All 32
  RestDefinitions reach `Ready`, and all 32 generated controller Deployments are created and
  `Available`, on `rest-dynamic-controller:0.85.2`, each with a readiness probe.

The third layer is the only one that would have caught 0.85.0 and 0.85.1: the first two never
create a generated Deployment. Every oasgen-provider release is checked at all three layers from
now on.

## 2026-11-18 — oasgen-provider 0.84.0 checked against this chart

Main at `e74d2a1` was checked against oasgen-provider 0.84.0:

- **Generated CRDs:** byte-identical to 0.83.1. All 32 resource CRDs and 32 Configuration CRDs
  match, the same 5 known warnings appear on both versions, and the positive control
  (`maxLength: 7` injected into `Label`) shows on both.
- **Admission:** all 32 RestDefinitions pass a server-side dry run against the 0.84.0
  `oasgen-provider-crds` chart, and the negative control (an integer `method`) is refused.
- **`configurationFields` changes** (#512, #828, #837) cannot reach this chart: every one of its
  32 RestDefinitions has `configurationFields: []`.
- **Required parameters with a GitHub default:** 0.84.0 now sends such a default itself
  (#835). Among the parameters and body fields of the operations this chart uses, only
  `OrgWebhook`'s `name: web` has one, and this chart's CRD already defaults that field, so the
  request does not change.
- **A create refused with `404`** is now recorded as failed and retried (#825), where before it
  stopped at `CreateOutcomeUnknown`. Measured on kind with `Issue`, 0.84.0 against 0.83.1 as
  the control. On 0.84.0 the CRs were retried and reached `Ready=True` with exactly 1 issue each
  once the repository existed; on 0.83.1 they were stranded with 0 issues.
  [Usage](usage.md#a-cr-stuck-after-an-unknown-create) has the per-version table and the
  measurement.

## 2026-11-18 — ci: the shared release path is pinned end to end

Since 2026-11-17 the four shared workflows from `krateo-platformops/.github`
(`release-oci`, `release-notes`, `lint-docs`, `security`) were pinned by commit. Inside them,
however, `release-oci` still called `chart-images`, `chart-version-guard` and `chart-push` at
`@main`, and `security` called `release-download` and `go-download` at `@main`. So a change to
`chart-push` on 2026-11-18 reached this repository's releases with no commit here. Decision:
the shared workflows pin their own internal calls by commit (krateo-platformops/.github#60,
#62), and this repository moves to that commit, `0144434`. A caller's pin now freezes the
whole path: none of the internal calls is left at `@main`, and the next level down calls only
third-party actions, which are out of scope for the pinning rule. The `pinned-uses` check moves
from 1.2.0 to 1.4.0.

The same day the pins moved again, to `e1d3e99` (krateo-platformops/.github#64). `chart-push`
at `0144434` put the registry password (`curl -u`) and then the registry's bearer token
(`-H "Authorization: Bearer …"`) on curl's command line, where other processes in the job can
read them. At `e1d3e99` both go to curl on stdin (`curl -K -`). The password is sent only to a
token realm on the registry's own host.

## 2026-11-17 — fix: `PullRequest` finds only open pull requests (state=open)

`PullRequest`'s findby listed every pull request (`state=all`) and matched `head` and
`base`. GitHub allows one open pull request per pair but any number of closed or merged
ones, so on a pair with history the list matched more than one, and the controller took
the first, which is the newest. Measured on kind with oasgen-provider 0.80.0, twice with the
old listing and once with the new one, on one repository with hand-made history:

- with `state=all`, a new CR adopted a closed pull request and opened nothing; a new CR
  adopted a merged one; a CR whose create never reached GitHub had its existence check
  satisfied by the newest closed pull request and was recorded as created. The controller
  then sent `PATCH` requests to the adopted closed pull requests. GitHub refused all of
  them (`422`), and that refusal is the only thing that kept them unedited.
- with `state=open`, the new CR opened its own pull request; the CR on the merged pair
  was refused by GitHub (`422 No commits between main and kog-d`) and created nothing,
  retrying the create 16 times in 4 minutes and then every resync; the CR whose create
  never landed stopped at `CreateOutcomeUnknown`; a CR whose own create landed still
  found it. Token never in the logs; clusters and repositories deleted.

The maintainer chose `state=open`. The cost is that a CR whose `status.number` is lost after its
pull request merged cannot find it again (see the usage guide). oasgen-provider#789, still a
draft, would make findby refuse when more than one item matches; with `state=all` that would
have left such CRs stuck, and with `state=open` it cannot fire. `hack/assert-drift-invariants.py`
now fails CI if the PullRequest findby stops sending `state=open`, or the UserRepository one
stops sending `affiliation=owner`.

## 2026-11-17 — oasgen-provider 0.80.0: #758 behaviour measured, same as 0.78.0

The `PullRequest` #758 run from 0.77.0 and 0.78.0 was repeated unchanged on 0.80.0. A create
against a repository that did not exist yet answered `404` and stayed pending (2 POSTs). Once
the repository and head branches existed with no pull request, both CRs reached
`CreateOutcomeUnknown` 12 s later, as on 0.78.0. Over a 6-minute hold, POSTs stayed at 2 and
GitHub showed 0 pull requests. A pull request opened by hand brought its CR to Ready, with
`status.number` set, after 93 s (94 s on 0.78.0). Removing `external-create-pending` from the
other CR, after checking it had no pull request, produced one POST and one pull request. This
run does not exercise 0.80.0's retry-budget fix (oasgen-provider#769), because no retry backoff
is in flight in it.

## 2026-11-17 — chore: the oasgen-provider requirement is declared, so the installer enforces it

Until now the requirement (≥ 0.76.0, except 0.77.0) was prose only: in the README, the docs and
`Chart.yaml`'s description. From 0.15.0, `Chart.yaml` also carries
`krateo.io/requires-oasgen-provider: ">= 0.76.0, != 0.77.0"`. The Krateo installer's floor gate
(`check-chart-requires-floors.py`, pointed out by the installer session) reads that annotation
from every pinned chart. It refuses a pin whose oasgen-provider version violates it, and it
refuses an annotation it cannot parse. The gate's own parser evaluates the constraint as false on
0.74.0 and 0.77.0, and true on 0.76.0, 0.78.0 and 0.80.0. The annotation applies only to chart
versions that carry it: a pin of 0.14.0 or earlier is not checked, and neither is a plain
`helm install`. `hack/assert-drift-invariants.py` now fails CI when the annotation, the
description and the README disagree. Negative controls: raising only the annotation, or deleting
it, both fail.

0.77.0 is also retracted by oasgen-provider itself: oasgen-provider#784, merged 2026-11-17, lists
it in `retracted-versions.yaml` for all three oasgen charts, with `use: 0.78.0`. The installer
reads that list on every pin, so 0.77.0 is refused whichever chart is pinned beside it.

## 2026-11-17 — oasgen-provider 0.80.0: renders identically, and our RestDefinitions are admitted

0.80.0 renders all 32 CRDs and 32 Configuration CRDs identically to 0.79.0, with the same 5
warnings and the maxLength control in both. The render does not cover the `RestDefinition` CRD
our templates must pass, so that was checked separately on kind. Its 0.74.0 → 0.80.0 diff only
adds lines: an optional `queries` on correlation and an optional `partialFields` on verbs. The
32 RestDefinitions rendered from main pass a server-side dry run on both versions with empty
stderr. A RestDefinition with an integer `method` is refused on both.

## 2026-11-17 — oasgen-provider 0.79.0: renders identically; webhook warning renamed

0.79.0 renders all 32 CRDs and 32 Configuration CRDs identically to 0.78.0, with the same 5
warnings and the maxLength control in both. Its crdgen (plumbing v1.93.0) now keeps a `not`
over `required` or `min/maxProperties` that older versions dropped with a `ConstraintDropped`
warning, which can make a CRD stricter. None of the 5 warnings in this chart is that one, so
nothing tightens here. The same holds for local builds of that dependency bump, rendered
before the release (oasgen-provider#767).

0.79.0 also renames the webhook-secret warning event from `UnmodelledKeysWouldBeRemoved` to
`UnmodelledKeysPresent`. The configuration guide now gives the reason per version. That is
taken from the release notes, not measured.

## 2026-11-17 — docs: a fine-grained token for `PullRequest` needs Contents: read

The usage guide listed `PullRequest` under the repository-write kinds and left the
fine-grained permission to GitHub's reference. keycloak-provider-kog ran this chart's
`PullRequest` kind with a single-repository fine-grained token. With only Pull requests:
read & write, reads succeeded but GitHub refused the create with `422` "not all refs are
readable". The controller retried it on every resync (oasgen-provider#768). Adding Contents:
read to the same token fixed it. The guide now states both permissions and how the failure
shows.

## 2026-11-17 — docs: #758 also measured on `Collaborator`

The same no-proxy setup as for `PullRequest`, on oasgen-provider 0.77.0 and 0.78.0, with the
CR's `login` set to the token's own account so that no invitation could reach anyone. The
`PUT` against a repository that did not exist yet failed with `404` and stayed pending. Once
the repository existed, the `affiliation=direct` list matched nothing. Over a 6-minute hold:
- neither version sent another `PUT`, and GitHub showed 0 direct collaborators and 0
  invitations;
- 0.77.0 showed `Creating`, with `CreateOutcomePending` events;
- 0.78.0 showed `CreateOutcomeUnknown` within 15 s, with `CannotInitializeManagedResource`
  events.

Only the stuck state was measured. The recovery steps would need a second organization
member's account. `UserRepository` stays unmeasured: `POST /user/repos` has no repository in
its path to make fail, so the stuck state cannot be produced without a proxy.

## 2026-11-17 — oasgen-provider 0.77.0 excluded; #758 measured on `PullRequest`, fixed in 0.78.0

The requirement is now oasgen-provider ≥ 0.76.0, except 0.77.0. It is stated, not enforced:
the chart has no version constraint on oasgen-provider, only prose in the README, the docs and
`Chart.yaml`'s description, so the installer's pin is what selects the version. On 0.77.0 a
`PullRequest`, `Collaborator` or `UserRepository` whose create outcome is unknown shows
`Creating` forever and nothing prompts anyone to act (#758). 0.78.0 restores
`CreateOutcomeUnknown` (#759).

Measured on kind for `PullRequest` on both versions, without a proxy. A create against a
repository that did not exist yet answered `404` and stayed pending. The repository and both
head branches were then created with no pull request, so the list matched nothing. Over a
6-minute hold, 4 minutes past the 2-minute grace, neither version sent a create.
- 0.77.0 showed `Creating`, with `CreateOutcomePending` events.
- 0.78.0 showed `CreateOutcomeUnknown` within 12 s, with `CannotInitializeManagedResource`
  events.

On both versions:
- A pull request opened by hand was found and tracked after 94 s.
- Removing the pending annotation, after checking GitHub, opened exactly one pull request.

`Collaborator` and `UserRepository` take the same path by reading the code; they were not run.
The usage guide gives the outcome per version and warns that an event filter keyed on
`CreateOutcomePending` finds nothing outside 0.77.0. 0.78.0 renders all 32 CRDs and 32
Configuration CRDs identically to 0.77.0: no new warnings, and the maxLength control holds.
That does not argue against the exclusion: #758 is controller behaviour, not schema, and both
tags build against the same plumbing (v1.60.0), so identical renders were expected.

## 2026-11-16 — docs: findby kinds do not re-create on their own after an unknown create; 0.77.0 hides them

The usage guide said `Collaborator`, `PullRequest` and `UserRepository` get out of a stuck
create on their own: create again 2 minutes after the object is reported absent. That was
wrong. Until the first observe these kinds are found only through `findby`, and a list in
which nothing matches is refused as "not proof of absence", so the 2-minute grace, which
needs a definite absence, never applies. Up to 0.76.0 such a CR stops at
`CreateOutcomeUnknown` like the others. oasgen-provider 0.77.0 marks that refusal transient,
so the CR instead shows `Ready=False/Creating` and retries forever with no prompt to act. When
the object was never created this never ends, and a parent composition reads it as still
converging. Reported to oasgen-provider from the source (no measurement: it needs a lost
answer on a create that did not land). Upstream agreed: #758, with the marking reverted in
#759 (not yet released). The guide now splits the three cases, gives the outcome per
version, and adds a query for the 0.77.0 state. 0.77.0 renders all 32 CRDs identically
to 0.76.0.

## 2026-11-16 — docs: the identifier fix for a stuck CR, measured after a real lost answer

The usage guide's recovery for a CR stuck at `CreateOutcomeUnknown` was measured on GitHub
through a `404`, which stands in for a lost answer. azuredevops-provider-kog has now measured
it after a real one on oasgen-provider 0.76.0. Its controller timed out after the vendor had
created the object, and the CR stopped at `CreateOutcomeUnknown` with only the pending
annotation. Writing the identifier through the status subresource brought it to `Ready=True`
on the next resync, about 3 minutes later. No annotation was touched, `NoIdentifierRecorded`
never appeared, and the vendor held one object throughout (1 triggered trial of 8). The guide
now cites it next to the GitHub measurement.

## 2026-11-16 — chore: oasgen-provider floor raised to 0.76.0

The documented floor goes from 0.61.0 to **0.76.0**. 0.76.0 is the first release where a
create whose outcome is unknown stops at `CreateOutcomeUnknown` instead of being sent again
(oasgen-provider#746, fixed by #747). Below it, `Issue`, `RepoDeployment` and a draft
`Release` can leave duplicate objects on GitHub with nothing tracking them (measured on 0.75.0
and on 0.76.0; see the entry below). The 32 CRDs render identically on 0.75.0 and 0.76.0, so
the raise changes no schema. 0.61.0's CRD-uninstall refusal and the earlier floors are now
subsumed. The maintainer chose to raise it. Which installer tag pins oasgen-provider 0.76.0, and when
each cluster rolls, are decided separately in the installer session.

## 2026-11-16 — docs: oasgen-provider 0.76.0 closes the fourth duplicate-create route; recovering a stuck CR, measured

0.76.0 (oasgen-provider#747) makes a create whose outcome is unknown stop instead of being
sent again. Measured on kind with two `Issue` CRs whose create GitHub refused with 404
(repository not yet created): one POST each, `Ready=False/CreateOutcomeUnknown` within 5 s,
only `external-create-pending` set and `external-create-failed` never, and no further POST
over a 200 s hold after the repository existed. One issue per CR was then created by hand.
Writing the issue number through the status subresource recovered the first CR in 76 s with
no create (`pending` + `succeeded`, `Ready=True`, one issue). Removing only the pending
annotation, the runtime message's advice, made the second CR create again at once: two issues
with its title, the CR tracking the new one, the hand-made one tracked by nothing. Both
outcomes match what oasgen-provider predicted before the run. The render of all 32 CRDs is
identical between 0.75.0 and 0.76.0. The usage guide now recommends 0.76.0 for `Issue`,
`RepoDeployment` and draft `Release`, documents both recovery steps with a query for stuck
CRs, and the configuration guide records that oasgen-provider#734 was closed.

## 2026-11-16 — docs: why the webhook kinds do not use `partialFields`

oasgen-provider 0.76.0 adds `partialFields`, which reads the resource before an update and
lays the CR's keys over the vendor's. On a webhook it would send back the `********` GitHub
returns for `config.secret`. A probe on a throwaway private repository in `krateo-blueprints`
showed that GitHub stores `********` as the new secret: the next ping was signed with that
string. The probe read each ping's `X-Hub-Signature-256` from the deliveries API, and its
control (the hook's original secret) matched first. The same probe confirmed that a PATCH
without the secret removes signing. `RepoWebhook` and `OrgWebhook` keep sending `config`
whole. The configuration guide records the measurement, and both RestDefinitions carry a
comment against adopting `partialFields`.

## 2026-11-16 — docs: the lost create answer is measured on 0.75.0

The previous entry measured 0.75.0 with a create GitHub refused, which takes the same path as
a lost answer but is not one. azuredevops-provider-kog has since measured the lost answer
itself on oasgen-provider 0.75.0. Its controller's request timeout was set below the vendor's
response time, so the create landed and the controller gave up waiting. 2 of 8 trials hit it.
Both sent the create again about 2 s after the timeout, with no existence check in between,
and left two objects for one CR. Each CR ended `Ready=True`, tracking only its last object,
and none reached `CreateOutcomeUnknown`. On 0.74.0 the same setup hit 4 of 5 trials, and 3
of them re-sent, leaving 2, 3 and 2 objects. In both versions the default-timeout control
created exactly one object. The usage guide now cites the 0.75.0 result. The remedy for a
stuck CR stays unmeasured, because no trial got stuck.

## 2026-11-16 — docs: oasgen-provider 0.75.0 does not close the fourth duplicate-create route

0.75.0 ships unstructured-runtime v1.22.0, the fix the previous entry named, but the route
stays open. rest-dynamic-controller's `CreateWithResult` returns `CreateResult{}` on every
vendor error (`restResources.go:1790` at 0.75.0). Its `Requested` field is false, and the
runtime treats `!created.Requested` as "nothing was committed" (`worker.go:1322` at
v1.22.0). It stamps `external-create-failed`, so the next pass sends the create again, and the
existence check that would catch a create that landed is never reached. The oasgen-provider
maintainers confirmed the reading and found the same zero value on the returns after a
successful create: response parsing, status projection and the status write. So a create
that landed and whose answer then failed to process is also sent again, with no network
failure involved. I read those returns at the tag too.

Measured on kind with released 0.75.0 (`rest-dynamic-controller:0.75.0`, chart main
e4c9bad, `kinds=Issue`). Two `Issue` CRs pointed at a `krateo-blueprints` repository that did
not exist yet, so GitHub refused each create with 404 and nothing was created. Every attempt
stamped `external-create-failed` in the same second as `external-create-pending`. The CRs
stayed `Ready=False/Creating`, and the create was sent again on backoff (about 4, 8 and 16 s
apart, then in later bursts). Neither CR reached `CreateOutcomeUnknown`.

Limits of the run:
- the harness was killed with SIGKILL about 6 minutes in, from outside;
- the controller-log capture failed, so there is no POST count from the log, only the
  condition and annotation series sampled every 5 s;
- the repository was never created, so nothing was duplicated on GitHub;
- the two remedies the run was built to compare were not reached: writing `status.number`
  on a stuck CR, and removing the `pending` annotation as the runtime's message advises.

Fix: oasgen-provider#747 (issue #746), planned for 0.76.0. The usage guide now says 0.75.0
does not close the route, and gives both triggers. The remedy for a stuck CR is still
unmeasured, and stays out of the docs until a release that can reach that state is measured.

## 2026-11-16 — docs: the webhook-secret warning (oasgen-provider#725) is measured on 0.74.0

oasgen-provider 0.74.0 adds the `UnmodelledKeysWouldBeRemoved` warning. It was measured on
kind with released 0.74.0 and two inactive repository hooks in a throwaway `krateo-blueprints`
repository. The CRs set `url`, `content_type` and `insecure_ssl` and no secret.
- **Out-of-band secret:** a secret added out of band, with the same `url`, `content_type` and
  `insecure_ssl`, produced one `Warning` per hook naming exactly `spec.config: secret` within
  about 65 s. Zero PATCHes went out, the secret survived a further resync, and the event count
  stayed flat. The control hook was never edited and kept its secret, with zero PATCHes for
  the whole run.
- **Edit:** editing `events` on the test CR sent the PATCH immediately, with no read before
  it. The `config` went whole and without the secret, and GitHub then showed the secret
  absent. No warning was emitted for the new generation, because the check runs only on a
  read and an edit goes straight to the update (oasgen-provider#734).

The configuration guide now says the warning is a hint from the periodic read, not a guard on
the edit. The same run surfaced the webhook `events` ordering defect (entry below). Evidence:
`durable/webhook725-kind` in the maintainer's session, not in the repository.

## 2026-11-16 — fix: webhook `events` is a set

The assets said GitHub echoes a webhook's `events` as supplied, and told authors to keep the
list in a stable order. That came from GitHub's response examples and was wrong. Measured on
throwaway inactive repository hooks in `krateo-blueprints`:
- **What GitHub stores:** across 8 writes (creates and PATCHes, 3 to 4 events in unsorted
  order, some with duplicates), a GET always returned the events sorted alphabetically and
  de-duplicated. A write's own response is not reliable: it usually echoes submission order,
  but twice it gave neither submission nor sorted order.
- **The loop it caused:** on oasgen-provider 0.74.0 with the chart as it was, a CR with
  `events: [push, pull_request]` sent a PATCH at each of the two resyncs held (108 s and
  288 s after create). The controller compared positionally against GitHub's
  `[pull_request, push]`.

The fix declares `uniqueItems: true` on `events` in the create and update bodies of
`RepoWebhook` and `OrgWebhook`:
- **Comparison:** oasgen-provider 0.62.0 and later read the update body's declaration and
  compare the array as a set.
- **CRD:** crdgen marks `spec.events` with `x-kubernetes-list-type: set`, so the apiserver
  refuses a duplicate instead of GitHub silently dropping it. On 0.74.0, only those two
  nodes change.

The same kind run then upgraded the chart in place to the fix:
- The CRD carried the set type within about 80 s.
- The controller observed twice with zero PATCH, and GitHub was unchanged.
- `[push, push]` was refused at admission (`Duplicate value: "push"`), where before the
  upgrade it had been accepted.
- The controller pod did not restart, so the new comparison was picked up from the
  regenerated document alone.

`OrgWebhook` is inferred from the same API shape (org-level writes are out of scope). GitHub's
OpenAPI does not declare `uniqueItems` here, so `hack/assert-oas-adherence.py` now detects
`uniqueItems` differences (`unique-added`, `unique-dropped`), and the four new deviations have
category-B exceptions. On 0.61.0, the chart's floor, the comparison stays positional. No CR on
our integration cluster used duplicate or unsorted events (0 `RepoWebhook`, 0 `OrgWebhook`).

## 2026-11-16 — docs: a fourth duplicate-create route is open on every release

The usage guide said `Issue`, `RepoDeployment` and a draft `Release` duplicate only below
oasgen-provider 0.71.0. That is true of the three routes 0.71.0 closed. A fourth route was
reported by the oasgen-provider maintainers, and I read it in the source at
unstructured-runtime v1.18.0, which oasgen-provider 0.71.0 and 0.73.0 ship.
- **Mechanism:** when the external create returns an error, `handleCreate` stamps the
  `failed` marker and returns the error, and the same Create event is requeued.
  `ExternalCreateIncomplete`, the gate on the existence check that would catch a create that
  landed, is true only while `pending` is newer than `failed`, so it is skipped.
- **Retry count:** the requeue stops at `NumRequeues >= maxRetries`, and maxRetries comes
  from `REST_CONTROLLER_MAX_ERROR_RETRIES`, default 5. So there are up to six POSTs.
- **The setting reaches the controllers:** the oasgen-provider chart's `rdc.env` is
  rendered into each generated controller's ConfigMap, so the variable can be set there.

Measured once by another provider, on 0.73.0 against a test vendor that stored the create and
then answered 500: six POSTs. Not measured on a GitHub kind. The fix is unstructured-runtime
v1.22.0 (#97, tag verified). No oasgen-provider release carries it as of this entry. The
three closed routes and their measurements are unchanged, and the "use 0.71.0 or later"
advice still stands for them. The docs now add the open fourth route instead of saying only
"below 0.71.0".

## 2026-11-16 — docs: the webhook-secret clearing is measured, not inferred

The configuration guide had called the clearing of a webhook HMAC secret set outside the CR
"MEDIUM-HIGH confidence … not live-verified". It is now measured, on a throwaway public
repository in `krateo-blueprints` with two inactive repository webhooks, each created with a
random secret:
- A `PATCH` with `config` = `url`, `content_type`, `insecure_ssl` and no `secret` (the body
  the controller sends when `spec.config.secret` is unset) removed the secret. The response
  and a fresh GET both lacked `config.secret`.
- The control `PATCH` touched only `active`, and the secret survived as `********`.

So the guidance stands: the CR is authoritative for the secret. One claim is corrected: the
loss can be seen. A set secret reads `********` and a cleared one is absent from the GET
body. `OrgWebhook` was not measured (org-level writes are out of scope); it is inferred from
the same API shape. oasgen-provider#725 (open) would make rest-dynamic-controller warn when
an update is about to drop a vendor-held key the CR does not set. Whether it reports
`secret` here is not yet known: it scopes the check to the update body, and our asset leaves
`secret` out of the update schema so that the mask is never compared.

## 2026-11-15 — docs: a CR can stop at Creating when its create result is unknown

Verify now describes a state its checks cannot list. The create is still marked pending,
and the runtime cannot tell whether the object exists. The controller then refuses to
create again and logs "cannot determine creation result - remove the
krateo.io/external-create-pending annotation if it is safe to proceed".
azuredevops-provider-kog observed this once, in 1 of 15 forced races on oasgen-provider
0.71.0, but did not capture the CR's annotations, so no cluster query is published for it.
The doc gives only the observed log line. The rest comes from reading the source of
unstructured-runtime v1.18.0 (`worker.go`) and rest-dynamic-controller 0.71.0
(`existence.go`, `restResources.go`):
- Kinds whose existence can be checked recover by themselves.
- Kinds with a GitHub-assigned identifier and no `findby` cannot be checked, so they stay
  stuck. Among them, `Issue`, `RepoDeployment` and a draft `Release` would duplicate on a
  second create.
- Removing the annotation leads to a `NoIdentifierRecorded` refusal, not a second create,
  while the `Creating` condition is set. That has not been measured.

## 2026-11-15 — docs: mapped-parameter `excludedSpecFields` entries keep a warning out; immutability was not the reason

Comments on 14 RestDefinitions, two OAS assets and four docs said each `excludedSpecFields`
entry for a parameter a mapping supplies was "a redundant no-op (oasgen warns it is not in the
schema), kept because `excludedSpecFields` is immutable (#290)". oasgen-provider #701 makes the
list editable, so we tested each entry before relying on that reason. On oasgen 0.71.0, chart main 2353b78, every one of
the 24 entries was rendered with and without itself through `oasgen-render`:

- The 17 mapped-parameter entries are redundant for the schema: the CRD is identical without them,
  because the `requestFieldMapping` already keeps the parameter off the spec.
- They are not inert. With the entry, generation is silent. Without it, oasgen warns that the
  mapping omits the parameter, which lands in `status.schemaWarnings` and a `SchemaWarnings`
  event on every generation. So the old claim had it backwards.
- The 7 findby query-parameter entries (`Collaborator` affiliation/per_page, `UserRepository`
  affiliation/sort/direction/per_page/page) are load-bearing: without each, the CRD gains that
  field. This also proves the test can see a difference.

All 24 entries stay. The comments now give the measured reason. Two of the edited comments are in
OAS assets (`repocontent.yaml`, `userrepository.yaml`), and oasgen hashes the raw OAS bytes, so
the `RepoContent` and `UserRepository` RestDefinitions regenerate their CRD (identical) and
redeploy once on the first upgrade to a chart that carries this change.

## 2026-11-15 — docs: duplicates possible on every version below 0.71.0, not below 0.68.0

The docs said `Issue`, `RepoDeployment` and draft `Release` could be created twice below
0.68.0, and that on 0.68.0 the create is no longer repeated. That was wrong: an inference
from #676's fix title, not from oasgen-provider's own 0.68.0 notes, which said the repeats
were not that fix's doing. A second route, a lost status write that leaves the CR with no
record of the create (#692), runs on the same guard code in every tag through 0.69.0. That
is checked at the tags: the condition-based guard is present in 0.67.0, 0.68.0 and 0.69.0
and replaced in 0.70.0. azuredevops-provider-kog measured duplicates from it on 0.69.0;
their 0.68.0 trial was void, so 0.68.0 rests on the code being identical. With the refusal
route on 0.69.0 and 0.70.0 (#696), the window is every version below 0.71.0. The usage
caveat now lists the three routes with their evidence, and the configuration table says
`< 0.71.0`.

## 2026-11-15 — docs: oasgen-provider 0.71.0 sends the create once

oasgen-provider 0.71.0 (#696, #697) was measured live on the same `DeploymentBranchPolicy`
setup, from the published charts and images (kind, real GitHub, throwaway repo deleted, a
fresh-policy control). The `dup` pattern was POSTed **once** in 5 minutes (0.70.0: 3), with
no list read and one redirect `Warning`. The CR held `Ready=False/NoIdentifierRecorded` and
`Synced=False/ReconcileError` steadily. The control reached `Ready=True` with its id. The
same code, built locally from the PR before the tag, gave the same result. The Verify query
matches the stuck CR on 0.71.0 and never the control. Rendered CRDs are byte-identical from
0.64.0 to 0.71.0.

## 2026-11-15 — docs: oasgen-provider 0.70.0, and a corrected Verify check

oasgen-provider 0.70.0 (#693, #694) was measured live the same day, on the same
`DeploymentBranchPolicy` setup as the entries below (kind, real GitHub, throwaway repo
deleted, a fresh-policy control). #694 works: the 303 is refused rather than followed, no
list is read, a `Warning` event names the redirect, and the CR keeps
`Ready=False/NoIdentifierRecorded`. The create is still repeated every resync: the `dup`
pattern was POSTed 3 times in 5 minutes, as on 0.69.0. The control reached `Ready=True` with
its id.

**Two corrections to the entry below.** First, the repeat is not the runtime's doing.
0.70.0's new log lines show it. The refusal returns an error, which the runtime records as
`Synced=ReconcileError`. On the requeue about 1 s later, Observe's branch for "the last
reconcile errored", which exists to retry a create the vendor refused, reports the resource
as absent, and the runtime creates. It is reported to oasgen-provider. Second, the Verify
check added below keyed on the age of `external-create-succeeded`. Every repeated create
re-stamps that annotation, so the check could never fire for a CR stuck in the repeat. On
the saved dumps it misses the reproduced CR on 0.69.0 (two runs) and on 0.70.0, and matches
only on 0.67.0. The check now keys on the CR's own `creationTimestamp`. On the same dumps it
matches the reproduced CR on all four runs and never the control.

## 2026-11-15 — docs: a Verify check that also catches the oasgen-provider 0.69.0 shape

oasgen-provider 0.69.0 (#687) stops a CR with no identifier from reporting `Ready=True`. Its
Observe refuses and writes `Ready=False/NoIdentifierRecorded`. Measured live on the same
`DeploymentBranchPolicy` setup as the #682 entry below (kind, 0.69.0, real GitHub, throwaway
repo deleted), the runtime then queues a Create about 1 s after the refusal, with nothing
changed on the object, on every resync. The `dup` pattern was POSTed 3 times in 5 minutes,
and a streaming watch showed the new reason held for only about 1.9 s each cycle before
`Creating` replaced it. GitHub refuses this kind's repeat with a 303, so no duplicate
appeared here. On a kind where GitHub assigns the id, the same path would create one. The
#682 entry's message query cannot see this shape, so Verify adds a check that does not
depend on wording: create recorded as succeeded more than 10 minutes ago, and never
observed. On saved dumps it matches the reproduced CR on 0.67.0 and 0.69.0 (two runs) and
never the healthy control. On 2026-11-15 it found 0 of 32 CRs on our integration cluster.

## 2026-11-14 — docs: duplicate creates on oasgen-provider < 0.68.0 (#676)

oasgen-provider 0.68.0 stops re-sending a create that reached the vendor but then lost the
status write that follows it (handler #681, runtime #683). Before it, the retry duplicated
any object GitHub accepts twice. To find which kinds those are, I measured it live on a
throwaway public repo in krateo-blueprints (deleted, 404 verified). For each kind I sent an
identical POST twice and then counted the objects through the list endpoint:

- **Duplicated:** `Issue`, `RepoDeployment`, and a `Release` with `draft: true`. Each gave
  201, 201 and 2 objects. A draft does not create the tag that the uniqueness check is on.
- **Refused:** `Label`, `Milestone`, `GitRef`, `ActionsVariableRepo` and
  `EnvironmentVariable` (409), `Autolink`, `RepoRuleset` ("Name must be unique"),
  `RepoWebhook`, `PullRequest` while open, and a published `Release`. Each held 1 object.
  `DeploymentBranchPolicy` answers 303 (see the #682 entry below).
- **Not measured:** `DeployKey` (deploy keys are disabled in krateo-blueprints, so both
  attempts got 422) and the six org-level kinds (repo-level writes only).
- The ten PUT kinds are idempotent.

Docs now tell users to run 0.68.0 or later. 0.68.0 trades the duplicate for the #682 latch
on kinds without `findby`, which includes all three that duplicate. The Verify query finds
such a CR. Render check: 0.67.0 and 0.68.0 produce identical CRDs for this chart (32 CRDs,
positive control passed). oasgen-provider 0.66.0 is retracted, so the `rules`-by-type floor
in the docs now reads 0.67.0. The chart's own comments still say `>= 0.66.0`, which stays
true.

## 2026-11-14 — docs: `DeploymentBranchPolicy` does not adopt an existing pattern (oasgen-provider#682)

Measured live (kind, oasgen-provider and rest-dynamic-controller 0.67.0, chart main 9d0d18d,
real GitHub, throwaway public repo in krateo-blueprints, deleted and 404 verified):

- **`dup`**, a CR for a pattern pre-created on GitHub: `POST` → `303 See Other` to
  `…/deployment-branch-policies` (the list) → the controller follows it → `200` with
  `{"total_count":2,"branch_policies":[…]}`. The create was recorded as successful, with no
  `status.id`. Over 5 minutes Observe made **no HTTP request** for it and set
  `Ready=True/Available` with the message *"Resource is assumed to be up-to-date. API call not
  found for FindBy."* No second create was sent, and GitHub still held exactly 2 policies.
- **`ctrl`**, a CR for a new pattern (positive control): `POST` → `200`, `status.id` set,
  `Observed=True`. This shows the setup can fill in the identifier, so `dup`'s missing one is
  a real result.

oasgen-provider traced the short-circuit in source, in Observe's findby branch of `restResources.go`. With no
resolvable identifier, no `findby` verb and a previous reconcile that did not error, Observe
assumes up to date. So the trigger is generic to the 29 kinds without `findby`, and the 303
is one way in. Upstream decided to stop assuming: such a CR will report a condition naming
the cause instead of `Ready=True`. Docs now warn in the CI/CD caveats and the overview table.
The Verify section gives a query for the message prefix *"Resource is assumed to be
up-to-date"*, which also catches the sibling *"Returned body is nil."* (a `204`/`304` read,
never compared). On 2026-11-14 that query found 0 of 32 CRs on our integration cluster.

## 2026-11-14 — feat(rulesets): `rules` matched by `type`, not by position

`RepoRuleset` and `OrgRuleset` declare `rules` as `x-kubernetes-list-type: map` keyed by `type`.
oasgen-provider 0.66.0 carries the extension into the CRD (#658) and compares the array by key
(#669). Earlier versions drop it, and nothing else changes.

Why, measured live on a throwaway public repo in krateo-blueprints (deleted, 404 verified):

- **GitHub reorders `rules` on update.** Create kept an unsorted 5-rule order. A PUT with the
  exact reverse returned the ORIGINAL order, in the PUT response and on the next GET. Compared by
  index, a CR that reorders its rules re-sends a PUT that changes nothing, and drifts forever.
- **GitHub rejects duplicate types**: `[deletion, deletion]` and two differently-parameterized
  `pull_request` rules are both `422 Invalid rule '<type>'`, while a single rule is `201`. So the
  key's uniqueness check at admission rejects nothing GitHub accepts.

Checked before the change:

- **Apiserver (kind v1.36.4):** the keyed CRD is accepted. A CR with distinct types is accepted,
  and one with a duplicate type is rejected (`Duplicate value`). A CR stored with duplicates under
  the old CRD stays updatable (spec, status, finalizer), because ratcheting holds.
- **No new `required`:** `type` was already required on every rule.
- **No live CRs touched:** our integration cluster has 0 RepoRuleset and 0 OrgRuleset CRs.

Measured on the same run, not fixable here: GitHub returns `bypass_actors` in its **own** order
whatever was sent (`[RepositoryRole 5, OrganizationAdmin, RepositoryRole 2, DeployKey]` came back
as `[OrganizationAdmin, DeployKey, RepositoryRole 2, RepositoryRole 5]`, on create and update). It
stays compared by index. It cannot be keyed, because the apiserver requires a list-map key to be
required or defaulted (oasgen refuses the CRD otherwise), and `actor_id` is absent by GitHub's design
for `OrganizationAdmin` and `DeployKey`. The docs now say to list it in GitHub's order. The real fix
is order-insensitive comparison of such arrays, oasgen-provider#617.

## 2026-11-13 — feat(rulesets): pull_request dismissal_restriction and required_reviewers

`RepoRuleset` and `OrgRuleset` now model the `pull_request` rule's `dismissal_restriction` and
`required_reviewers`, as GitHub's description defines them. They were held as "nested actor unions,
waiting for oasgen-provider#563". That premise was wrong. In the pinned description (fa8d7bfb),
`repository-rule-params-actor` and `repository-rule-params-reviewer` are plain `{id, type}`
objects, and no union appears anywhere under either field. A union detector confirmed it, controlled
by fields that are unions (Issue title, labels, issue_field_values) and fields that are not (body,
assignees).

- **Adherence:** 193 deviations go down to 185 (8 entries removed).
- **Render:** with oasgen 0.64.0, both fields appear in both CRDs, and every other parameter is
  unchanged.
- **Apiserver (kind v1.36.4):** a valid CR is accepted and stored as sent. A missing `enabled`, an
  actor type outside the enum, a reviewer without `id`, and a reviewer type other than `Team` are
  all rejected.
- **Drift:** a CR that omits the fields compares nothing new. A CR that sets them has
  `allowed_actors` and `required_reviewers` compared by index, like `rules`.
- **Live, approved by the maintainer:** a throwaway repo and team on the Team-plan org, both deleted
  afterwards. GitHub accepted all three actor types and returned both arrays in submit order, on
  POST, two GETs and a re-PUT. Only the key order inside a reviewer entry changed, and that is a
  map, so it doesn't count as drift.

## 2026-11-13 — docs: why the three findby query rows stay held

Rows 8b (Collaborator), 21b (PullRequest) and 39 (UserRepository) of the adherence exceptions are
dropped list-query parameters. Their reason said a declared query parameter "becomes a spec field".
That was incomplete: `excludedSpecFields` keeps a parameter off the spec, and Collaborator already
uses it that way. The rows now state the two real blockers, both measured:

- **Name collisions.** `permission`, `head`/`base` and `visibility` are already spec fields, so the
  spec value would be sent as the list filter. No exclusion can separate one name's two meanings.
- **excludedSpecFields is immutable.** The other five (`direction`, `sort`, `before`, `since`,
  `type`) would need new `excludedSpecFields` entries. All three live RestDefinitions already declare
  that list, and the RestDefinition CRD refuses any change to it (`self == oldSelf`). Adding entries
  means deleting and recreating the RestDefinition.

Each row also gains a `restore:` note. The deviation count is unchanged at 193.

## 2026-11-13 — ci: no `default` in a response schema

The OpenAPI adherence check now refuses a `default` anywhere in an asset's response schemas. Until
now it refused new defaults only in request bodies.

Why it matters: oasgen carries a response-schema `default` into the generated CRD's status. Measured
with oasgen-render 0.63.1: Label `node_id` rendered as `{"type":"string","default":...}`, with no
warning. Normally, a null that GitHub returns is written by rest-dynamic-controller and then pruned by
the apiserver, because oasgen does not carry `nullable`. On our integration cluster, open PRs have no `merged_at` key at
all. But the apiserver does not prune a null on a field that has a default; it stores the default
instead. So status would show a value GitHub never sent.

Today the chart has 0 such defaults across 1,419 response nodes. GitHub's own response schemas for
the same 123 operations carry about 600, so copying one verbatim brings them along. A negative control
(the probe default injected into a scratch copy) fails the check on all three Label operations. The
mechanism was raised by the openstack-nova-operator-kog session.

## 2026-11-12 — chore: oasgen-provider floor raised to 0.61.0

The documented floor goes from 0.52.0 to **0.61.0**. 0.61.0 is where oasgen-provider refuses to
uninstall a generated CRD whose instances it cannot count when a RestDefinition is removed (#576).
Below it, narrowing `kinds` or uninstalling the chart can cascade-delete live CRs (measured on
0.60.0; see the 2026-11-12 docs entries below). 0.52.0's `spec.serverURL` is still why
`githubBaseUrl` needs that version, and the earlier floors are now subsumed. The maintainer chose to raise it
in the release after 0.10.0, tagged once demo runs oasgen ≥ 0.61.0. Our integration cluster runs 0.61.0 since installer
0.3.603.

## 2026-11-12 — docs: recovering from a Repository CRD stuck Terminating

usage.md now explains how to recover from a CRD left `Terminating` / `InstanceDeletionInProgress` by
the pre-0.61.0 RestDefinition-delete hole. The deletions are pending: when the controller comes back,
it runs them. Measured on kind (oasgen 0.60.0, in-cluster fake API that logged every request): once
the RestDefinition was re-applied, the unannotated CR received 1 DELETE and the orphan-annotated one
received 0. The remedy is to annotate before restoring. The maintainer asked for the section.

## 2026-11-12 — docs: the orphan annotation's one override, and the RestDefinition-delete hole before oasgen 0.61.0

- `krateo.io/management-policy: observe-delete` overrides `deletion-policy: orphan`
  (unstructured-runtime `ShouldDelete`). Pointed out by oasgen-provider; on our integration cluster no github kind sets
  a management policy.
- usage.md said removing the `Repository` RestDefinition never cascades to the CRs. On kind with
  oasgen 0.60.0, deleting a RestDefinition while its kind could not be listed (CRD `served: false`)
  uninstalled the CRD with 1 live CR. The apiserver marked the CR for deletion
  (`InstanceDeletionInProgress`), and Undeploy had already removed its controller. oasgen 0.61.0
  refuses the same input (#576), and so does #611 (#609). The rule is now in the docs: do not
  narrow `kinds` or uninstall on a cluster with live CRs below oasgen 0.61.0. The chart floor
  stays 0.52.0 for now and moves to 0.61.0 in the next release (the maintainer, 2026-11-12).

## 2026-11-12 — feat: UserRepository `visibility` limited to public|private

GitHub's `POST /user/repos` declares no `visibility`. The field is kept so it can be set at creation
(oas-adherence-exceptions row 38b), and it was a free string. The maintainer chose to enumerate the two values
a personal repository can have, `public` and `private`. `internal` exists only in organizations, so,
unlike `Repository`, UserRepository does not accept it. A typo is now rejected at apply instead of
reaching GitHub. No UserRepository CRs exist on our integration cluster or demo. Found during the 0.10.0 post-roll check
on our integration cluster, which also corrected docs/api.md: it still said Repository `visibility` had no enum.

## 2026-11-11 — fix: ruleset rule types as GitHub accepts them; the adherence check sees inside unions

`assert-oas-adherence.py` now compares a flattened union field by field with the merge of GitHub's
members, so the ruleset `rules[]` model is checked rather than skipped. What it found:
- **OrgRuleset carried `merge_queue` and `license_compliance_scanning`**, which GitHub's org-ruleset
  schema lacks. The maintainer asked for a live test first. A disabled org ruleset matching no repository
  (deleted afterwards, 0 left) was refused for both with "Invalid property /rules/0: data matches no
  possible input", while a `deletion` control was accepted. Both types, and merge_queue's 7
  parameters, are removed from OrgRuleset. No OrgRuleset CRs existed on our integration cluster.
- **RepoRuleset lacked `code_coverage`** (`minimum_coverage`, `max_coverage_drop`) **and
  `code_quality`** (`severity`). Both are added. oasgen turns `number` into `integer`, so coverage is
  in whole percentages for now.
- **`require_extra_approval_for_unattributed_changes`** (pull_request, boolean) is added to both kinds.
- Kept as reasoned exceptions: `dismissal_restriction` and `required_reviewers` (nested actor unions,
  held for oasgen-provider#563) and OrgRuleset's repository_id / repository_property targeting.

## 2026-11-11 — feat: enums as GitHub defines them (visibility, PR state, ruleset target)

The three category-D enum differences found by the type/enum check (#69):
- **Repository `visibility`** gets an enum. It is `public`, `private` and `internal`: GitHub's create
  body lists only the first two, but its GET schema documents `internal`, and Enterprise
  organizations create internal repositories, which `githubBaseUrl` now supports (the maintainer's choice).
  It is listed as a reasoned exception, `enum-added` (C).
- **PullRequest PATCH `state`** gets GitHub's `open|closed`. It is update-only, so it is not yet
  settable from a CR.
- **OrgRuleset `target`** gains `repository` (POST and PUT), as GitHub allows.
None of the 15 Repository CRs on our integration cluster sets `visibility`, and adding an enum value cannot invalidate a
ruleset.

## 2026-11-11 — ci: the adherence check compares types and enums too

The maintainer chose to extend `hack/assert-oas-adherence.py` beyond fields and `required`. It now also reports
`type-narrowed`, `type-changed`, `enum-dropped`, `enum-added`, `enum-narrowed` and `param-type`.
`nullable`/`null` are ignored (oasgen does not carry them), and a scalar `oneOf` counts as a union of types.

On main it found 54 more differences, each now listed with a reason:
- **40 C:** server-assigned ids (release_id, hook_id, pull_number, ...) declared as strings because they
  are read from status, which the controller writes as text. `workflow_id` is the file-name handle.
- **5 C, blocked on oasgen-provider#563:** narrowed `oneOf` unions: Issue `title`/`milestone`/`labels[]`,
  CustomProperty `default_value`. Webhook `insecure_ssl` stays C on its own, because GitHub returns the
  string form.
- **1 B:** TeamRepo `permission` is limited to the five base levels; custom roles are not observable and
  would PUT forever.
- **3 D to restore:** Repository `visibility` enum, PullRequest PATCH `state` enum, OrgRuleset `target`
  value `repository`.

Negative controls: changing Release `tag_name` to integer fails as `type-changed`; dropping `closed`
from Milestone `state` fails as `enum-narrowed`.

## 2026-11-10 — feat: GitHub Enterprise through `githubBaseUrl`

Closes the GitHub Enterprise parity gap with the legacy github-provider. The maintainer's choices: one value
for every kind, oasgen floor raised to 0.52.0, validation by oasgen's own URL rule.

- **`githubBaseUrl`** (values and values.schema.json, empty by default) renders
  `spec.serverURL` on all 32 RestDefinitions through one helper, and nothing when empty.
- **oasgen-provider ≥ 0.52.0 is now the floor**: 0.52.0 adds `spec.serverURL`. Below it the field
  would be pruned silently and requests would go to api.github.com with the Enterprise token.
- **Fails closed by construction**: oasgen replaces `servers[0]` and builds the host policy from it,
  so api.github.com is not reachable from an Enterprise install.
- **`hack/assert-server-url.py`** (lint job `server-url`) checks the value reaches every
  RestDefinition when set and none when unset, and that every asset has the single
  api.github.com server with no per-operation `servers`. Negative control: removing the include
  from one template fails it.

## 2026-11-10 — fix: RepoWebhook create requires what GitHub requires (nothing)

Deviation review row 32. GitHub's repos/create-webhook body requires nothing; the asset required
`config` and `config.url`, copied from the org-webhook endpoint, which does require them. The two
`required` lists are removed. This only relaxes validation, so no existing CR can be invalidated. A
hook created without a url is GitHub's to refuse.

## 2026-11-10 — feat: RepoContent author and committer as GitHub defines them

Deviation review row 25 and the two nested entries `assert-oas-adherence` found:
- the PUT body's `author`/`committer` gain `date` and require `name` and `email` inside each, as
  GitHub does (it answers 422 when either is missing). The objects themselves stay optional;
- the DELETE body gains `author`/`committer` (GitHub requires nothing inside them there). They are
  the CR's own spec fields, so the deleting commit carries the same identity as the writes.
RepoContent no longer has any entry in `hack/oas-adherence-exceptions.yaml`. There were 0
RepoContent CRs on our integration cluster when the `required` tightening was made, so no existing CR can be
invalidated there.

## 2026-11-10 — feat: PullRequest carries GitHub's head_repo and issue; maintainer_can_modify measured

- **Row 20 (category D):** `head_repo` and `issue` are added to the create body as GitHub publishes
  them; both act once, at create. `title` is no longer required, because GitHub requires only `head`
  and `base`, with `title` required unless `issue` is given. That is a cross-field rule a CRD cannot
  express (oasgen-provider#396).
- **Row 22, measured instead of assumed.** The maintainer asked for a live test before restoring
  `maintainer_can_modify` to the update body. On a throwaway same-repo PR in krateo-blueprints,
  GitHub stored `false` when create sent `true`, and refused `PATCH true` with 422 "Fork collab can
  only be enabled on cross-repo pull requests". As a compared field it would 422 every reconcile for
  a CR setting `true`, so it stays create-only and the exception moves from C to B with that
  evidence. The repository was deleted at the end of the probe (confirmed gone).
  `docs/design-pullrequest.md` gets a dated correction: its premise ("the PATCH can never fix it")
  was wrong, though its conclusion holds.

## 2026-11-10 — feat: Repository and UserRepository carry GitHub's merge settings

Deviation review rows 28, 30b, 38a and 41b (category D): 61 fields GitHub's create and update
bodies define were missing. They are copied from GitHub's description (type, enum, description),
with every `default` stripped (frozen-defaults rule, oasgen-provider#562).

- **Compared and fixable when set:** `allow_auto_merge`, `allow_merge_commit`, `allow_rebase_merge`,
  `allow_squash_merge`, `delete_branch_on_merge`, `is_template`, `merge_commit_title`/`_message`,
  `squash_merge_commit_title`/`_message`, `use_squash_pr_title_as_default` (Repository). They are in
  both bodies and GitHub's GET returns them; the response schema gains them so the compare sees them.
- **Create-only:** `has_downloads`, `custom_properties` (Repository), `has_discussions`
  (UserRepository) and `team_id`.
- **Update-only, declared but not settable yet:** `allow_forking`, `allow_update_branch`,
  `has_pull_requests`, `pull_request_creation_policy`, `security_and_analysis`,
  `web_commit_signoff_required`. oasgen builds the spec from the create body (oasgen-provider#491).
- Existing CRs are unaffected: a field a CR does not set is not compared, and the outgoing PATCH is
  filtered to declared fields. All 15 Repository CRs on our integration cluster set none of them.
- `hack/oas-adherence-exceptions.yaml` loses the four entries (61 fields): 143 differences remain.

## 2026-11-10 — ci: every deviation from GitHub's OpenAPI is listed and checked

The maintainer asked for the chart to be 100% adherent to GitHub's OpenAPI. The deviation review that
followed found 55 field-level deviations; this adds the gate that keeps the list complete.

- **`hack/assert-oas-adherence.py`** (lint job `oas-adherence`) compares each of the 123
  verbs with GitHub's operation at the pinned commit: parameters, body properties and
  `required`, recursing into nested objects (the review compared top-level fields only, and
  the nested comparison adds 13 entries, e.g. RepoContent's author/committer `date` and the rulesets' flattened `rules[]` union).
- **`hack/oas-adherence-exceptions.yaml`** holds every difference (204 at main 96e75dc, in 65
  entries) with its category and reason. #58–#62, merged the same day, restored 24 fields and
  deleted their entries. The remaining category D entries say `todo` or name the issue holding
  them (oasgen-provider#563 for Issue `issue_field_values`).
- **Defaults are frozen** (the maintainer, 2026-11-10): no new asset copies a GitHub `default`; the 34
  existing declarations (29 kind/field pairs) are listed with GitHub's own value. Removing `make_latest`'s default from #58 was
  the first application.
- Negative controls: restoring a field without deleting its entry fails as stale; adding a
  `default` fails as NEW DEFAULT.

## 2026-11-10 — feat: Repository and UserRepository delete the GitHub repository, as GitHub's API defines

The chart now follows GitHub's OpenAPI description: every kind exposes every operation GitHub
defines on the paths it uses. `Repository` and `UserRepository` were the two exceptions, with no
`DELETE /repos/{owner}/{repo}`. They now have it.

- **Deleting the CR deletes the repository**, code and history included. To keep it, annotate the
  CR `krateo.io/deletion-policy: orphan` before deleting it: rest-dynamic-controller then releases
  the finalizer without calling GitHub (unstructured-runtime `ShouldDelete`).
- **A `UserRepository` that adopted an existing repository** deletes it too; annotate it to keep it.
- **Why it was absent:** oasgen-provider #125. oasgen dropped a RestDefinition's CRD unconditionally,
  which would have run this DELETE for every repository the kind created. oasgen now refuses to drop
  a CRD that still has instances, so the verb is safe to have.
- **The portal's builder-publish chart** annotates the `Repository` it renders with
  `deletion-policy: orphan`, so uninstalling a publish keeps the published repository. This release
  reaches our integration cluster only after that portal change has rolled.
- **New CI check, `oas-operations`:** fails if a kind leaves out an operation GitHub defines on one of
  its paths. It reads GitHub's description at a pinned commit, verified by SHA-256. A list GET on a
  POST collection is allowed, and so is one documented exception (Collaborator's check-collaborator).

## 2026-11-07 — feat: publish both charts to the helm index, not only GHCR

The organisation adopted one publishing standard (krateo-blueprints/charts `PUBLISHING.md`):
a chart in GHCR and missing from the helm index is not published, because the Marketplace
installs from the index. Both of this repo's charts were GHCR-only.

- **Channel `operators`:** neither chart has a CompositionDefinition, so neither is a
  blueprint, and the publisher refuses a non-blueprint in `blueprints`.
- **Same bytes:** after the shared `release-oci` push, the release pulls both charts back from
  GHCR and hands those archives to the publisher. The shared workflow's own archives could
  differ (fresh timestamps, or a skipped push of an identical version). A dry run against
  0.7.5 pulled exactly the published digests.
- **Refuse before publishing:** the tag must be plain semver, the tagged commit must have a
  successful `lint.yaml` run, and `CHARTS_PUBLISH_TOKEN` must be set, all checked before GHCR
  holds anything.
- **Names are free:** neither `github-provider-kog` nor `github-provider-kog-config` had an
  entry in either channel's index, so the one-owner-per-name rule has nothing to refuse.

## 2026-11-07 — docs: fields only the PATCH body accepts cannot be set from a CR

The docs said `spec.state: closed` closes an `Issue`, and that `Repository` and `UserRepository`
compare and push `default_branch` and `archived`. Neither holds. oasgen builds the spec body from
the create verb alone and merges only *parameters* from the other verbs, so a field that exists
only in the PATCH body never becomes a spec field: it can't be set, compared or sent.

- **Measured on our integration cluster:** the `Issue` CRD's spec has no `state` or `state_reason`. A server
  dry-run of the sample with `state: closed` is rejected by a strict apply (`unknown field
  "spec.state"`), and a non-strict apply silently drops it.
- **All 32 kinds checked** against the live CRDs. The affected PATCH-body-only fields are `Issue`
  `state`/`state_reason`, `PullRequest` `state` (already documented correctly), `Repository` and
  `UserRepository` `default_branch`/`archived`, and `GitRef` `force` (not reachable under its
  `identifiersAndStatus` scope anyway).
- **Corrected:** the `Issue` sample, `rd-issue.yaml`, `assets/issue.yaml`, `test-userrepository.yaml`,
  `api.md`, `configuration.md`, `usage.md`, `overview.md`, `examples.md` and `llms.txt`. The compared
  sets are `{title, body}` for `Issue` and `{description, homepage, has_issues, has_wiki,
  has_projects}` for both repository kinds.
- **No behaviour change.** The RestDefinitions are unchanged. The `assets/issue.yaml` comment edit
  moves that kind's `oasHash`, so the `Issue` CRD regenerates once on the next roll, with the same schema.
- **Upstream:** update-only spec fields are requested in
  [oasgen-provider#491](https://github.com/krateo-platformops/oasgen-provider/issues/491). Declaring
  such a field on the create body and deleting it with a create `requestTransform` was considered
  and rejected, because the asset would then misstate GitHub's create contract.

## 2026-11-06 — PullRequest findby read page 2 on a cluster

The 2026-11-02 pagination fix was checked by render and dry-run only. This run tested it on
our integration cluster with rest-dynamic-controller 0.48.0, against a throwaway repository with 105 pull
requests, so `per_page=100` left #1 to #5 on page 2.

- **Page 2:** a `PullRequest` CR with no `status.number`, whose PR exists only on page 2, adopted
  #2 in under 20 seconds. A control CR on page 1 adopted #104.
- **No write:** the repository stayed at 105 PRs, and neither PR's `updated_at` moved.
- **Stable:** both CRs were still `Synced=True` after the next poll, about 3 minutes later.

This also covers recovery by `head` and `base`, using a new CR rather than one that lost its
status. It does not cover running out of `maxPages`, or a list changing during the walk.

## 2026-11-06 — feat: a second chart for the publishing Configurations

No chart created the `RepositoryConfiguration` and `PullRequestConfiguration` that builder
publishing needs. The ones on our integration cluster were applied by hand, so a fresh install or a child
Krateo did not get them. They can't go in the main chart, because their CRDs don't exist until
oasgen-provider has processed its RestDefinitions, and a kind with no CRD can't be rendered.
`github-provider-kog-config` carries them as a separate component, which the installer holds
back with `deps` and `requiresApiGroups`.

- **Same repo, same tag.** The shared release workflow publishes every first-class chart, and
  the two charts are coupled by the auth scheme in `chart/assets`.
- **Verified:** the render equals both live objects on our integration cluster on apiVersion, name, namespace
  and spec; core-provider's generator gives a CRD with no warnings, and it passes the API
  server's CRD validation; `hack/assert-config-chart.py` fails on a kind `chart/` doesn't have
  and on a non-bearer asset.
- **Not yet verified:** the chart through a composition on any cluster, and taking over objects
  that were applied by hand.

## 2026-11-06 — feat: choose which kinds render

Every kind runs a controller pod, so a child Krateo with a 100-pod quota could not fit the chart and still
publish through the builders. `registerOnly` was not the answer: without the `github.krateo.io` group every
default `BuilderPublish` fails at render. The new `kinds` value lists the kinds to render, and
`kinds: [Repository, PullRequest]` takes the provider from 33 pods to 3.

- **The default changes nothing.** `kinds` is empty, and the render is byte-identical to published 0.7.3.
- **Empty means all** because a default of 32 names would be stored on the composition and would hide any kind
  a later chart adds.
- **Verified:** render of the default, an explicit empty list and the two-kind list, where both RestDefinitions
  and ConfigMaps equal 0.7.3's; an unknown name fails the schema; core-provider's generator gives a CRD with
  the 32-name enum and no warnings, and it passes the API server's own CRD validation.
- **Not yet verified:** a composition on a cluster using the list, and removing a kind from a running install.
  The removal note in `configuration` comes from reading oasgen-provider, not from a run.
- `hack/assert-kinds.py` runs in CI: nothing else ties the guard in each template to its Kind or to the
  schema enum.

## 2026-11-06 — docs: a RestDefinition is not free

`values.yaml`, `overview`, `index` and `configuration` said a RestDefinition costs nothing until a CR of its
kind exists. That was false: oasgen-provider runs one `rest-dynamic-controller` pod per RestDefinition, CR or
not. Our integration cluster runs 32 controllers plus one composition controller, and only `Repository` and `PullRequest`
have resource CRs. The claim mattered when a child Krateo sized its pod quota, where the chart's 33 pods hit a
100-pod limit and 6 were refused. No chart behaviour changes. Controllers that scale to zero until a first CR
exists are proposed in oasgen-provider#481.

## 2026-11-05 — test(environment): 0.7.3 verified through a controller; sample corrected

The 0.7.3 entry below says no `Environment` CR had run through a controller. One has now: our integration cluster, chart
0.7.3, RDC 0.48.0, one writer, on a throwaway public repo that was deleted after.

- **A CR setting `wait_timer`, `prevent_self_review` and `reviewers` converges:** `Ready=True` with no further
  updates over 400s.
- **Drift is reverted:** an out-of-band change to `wait_timer` and `reviewers` was undone in 130s, and the CR
  then stayed quiet for another 400s.
- **Weaker evidence, two copies of the test ran together:** a field the CR omits survived an update, and each
  field reverted on its own. Neither test copy wrote a target value, so only the controller could have
  restored them, but those arms were not repeated with one writer.
- **`chart/samples/test-environment.yaml` was wrong for 0.7.3.** Its comment called `reviewers` write-only,
  and it set `prevent_self_review: true` without reviewers, which re-applies forever. Fixed. No asset changed,
  so no CRD regenerates; the sample reaches users with the next chart release.
- **Still not through a controller on 0.7.3:** `Collaborator`, `RepoContent`, `UserRepository`.

`docs/upgrading.md` also gains the cleanup for the `DeploymentConfiguration` CRD the 0.6.0 rename left behind.

## 2026-11-05 — release 0.7.3 (appVersion 0.1.9): Environment drift, spec-parameter docs

Rolls up the three PRs merged since **0.7.2** (#35–#37). `appVersion` moves `0.1.8` → `0.1.9` because the
trimmed OpenAPI **assets** changed in #35 and #36. The chart `version` is still the release tag. No new
kinds; the count stays **32**.

- **#35: `Environment` observes `wait_timer`, `prevent_self_review` and `reviewers`.** They were write-only,
  so a UI edit was never seen or reverted. See the dated entry below, including the one non-convergent case.
- **#36: seven `findby` exclusions are documented as load-bearing.** Comments and docs only.
- **#37: the stale kind count is gone from the `resourceGroup` description.** It said 29, and it also appears
  in the composition CRD's field description. That description is the only change to the composition CRD.

This entry also restores the 0.7.2 release heading, which #35 overwrote.

Upgrade notes for this roll:

- **Plain `helm upgrade` from 0.7.2, no migration.** None of the oasgen-immutable fields moved on any of the
  32 kinds, and `Environment` is the only `RestDefinition` whose spec changed (its get `responseTransform`).
- **Four OpenAPI documents changed:** `Collaborator`, `Environment`, `RepoContent` and `UserRepository`. Their
  `oasHash` moves, so oasgen regenerates those four CRDs. Rendered with oasgen-render 0.51.0 and 0.52.0, all
  32 CRD specs, all 32 Configuration CRD specs and the findings match 0.7.2, so no schema change is expected.
  That is a render result, not a reading of a stored CRD.
- **`Environment` CRs now revert out-of-band changes to fields they set.** A CR that sets `wait_timer`,
  `prevent_self_review` or `reviewers` is compared against GitHub on those fields, so a UI edit is overwritten
  on the next update. A CR that omits a field still leaves it alone.
- **`prevent_self_review: true` without `reviewers` re-applies forever,** by GitHub's design. Set it only with
  a non-empty `reviewers` list.
- **Not tested end to end:** the transform was verified live against GitHub, but no `Environment` CR has run
  through a controller on this chart version.

## 2026-11-05 — fix(docs): seven findby `excludedSpecFields` entries are load-bearing, not redundant

The chart stated that oasgen builds the spec from the create operation alone, so a parameter of any
other verb could never be a spec field, and called the `findby` exclusions redundant no-ops (the
2026-11-02 entry). Half of that is wrong. `getBaseSchemaForSpec` takes the **body** from create, but
`addParametersToSpec` loops over every verb, so **parameters merge from all of them**. Authorization
headers aside, a parameter stays off the spec only if a mapping supplies it (on any verb) or
`excludedSpecFields` names it.

Measured by removing 9 exclusions from a scratch request and rendering with oasgen-render 0.43.0 and
0.51.0, with an unmodified render of each as the control. Both versions agree:

| kind | exclusion removed | result |
|---|---|---|
| `Collaborator` | `affiliation`, `per_page` | **added to the spec** |
| `UserRepository` | `affiliation`, `sort`, `direction`, `per_page`, `page` | **added to the spec** |
| `RepoContent` | `ref` | stays absent (mapped) |
| `UserRepository` | `owner` | stays absent (mapped) |

So those seven entries are what keep the fields off the CRD. What they protect is the CRD surface, not
the request. A verb's static `queries` are set before spec is read and win over it, so
`spec.affiliation: all` would still send `affiliation=direct` (measured with a `BuildCallConfig` test
at 0.51.0; the order is the same at 0.43.0 and 0.48.0). Dropping an entry would give users a field that
silently does nothing, and could not reintroduce the false-exists bug the old comments credited it
with preventing: the static query prevents that. The 15 server-assigned
ids and `RepoContent`'s `ref` and `UserRepository`'s `owner` are redundant as stated, but because they
are mapped, not because they are absent from create. oasgen-provider's own test showed the premise was
wrong: an unmapped required path parameter on `get` only is present and required in the generated
spec.

**Behaviour does not change.** Of 314 parameters across the 32 kinds, no spec field exists only through
a non-create verb's parameter, so the wrong belief left nothing accidentally user-settable. The risk
was to the next kind written from these docs. `docs/configuration.md` now says to exclude or map every
parameter a user must not set, and `hack/assert-drift-invariants.py` fails if any of the seven entries
goes. Comments in the Collaborator, RepoContent and UserRepository assets changed, which moves their
`oasHash`, so those three CRDs regenerate when this ships; a render before and after is identical.

## 2026-11-04 — feat(environment): observe wait_timer / prevent_self_review / reviewers via a responseTransform

`Environment` could SET `wait_timer`, `prevent_self_review` and `reviewers` through the create-or-update
PUT, but GitHub returns them only nested in the `anyOf`-typed `protection_rules` array, never as
top-level keys — and oasgen has no anyOf, so the asset omitted it and the three fields were write-only:
a UI edit was never observed or reverted. This closes that gap the same way `BranchProtection` closes
its GET/PUT shape asymmetry: a whole-document `responseTransform` on the get verb flattens
`protection_rules` back into the top-level PUT shape (`wait_timer` int, `prevent_self_review` bool,
`reviewers` as `[{type, id}]` sorted by `(type, id)`), passing `id` / `node_id` / `name` / `url` /
`html_url` / `created_at` / `updated_at` / `deployment_branch_policy` through unchanged so the identifier
and `additionalStatusFields` survive. The three are declared as plain top-level properties in the GET
response schema (no anyOf), so the generated CRD and the drift comparison see them; `deployment_branch_policy`
is unchanged.

Absent-rule defaults make a CR converge. **Verified live 2026-11-03** (public throwaway repo, since
deleted): the transform's output equals GitHub's actual stored state in every case. GitHub's
protection-rule PUT is a **merge** — omitting a key keeps the current value — and an explicit
`wait_timer: 0` removes the wait_timer rule while `reviewers: []` removes the required-reviewers rule.
So the transform normalizes an absent wait_timer rule to `0` and an absent required-reviewers rule to
`reviewers: []` + `prevent_self_review: false`, exactly the state an explicit `0` / `[]` / `false`
produces — those CRs converge; and a CR that OMITS a key never sends it (no requestTransform) and never
compares it, so the out-of-band value is left untouched. Environment therefore does **not** silently
overwrite, and it leaves the "write-only, silently overwritten" class in the whole-value docs.

One non-convergent case by GitHub's design (not a transform defect), confirmed live: `prevent_self_review`
is carried inside the required-reviewers rule, so `prevent_self_review: true` with an empty/absent
`reviewers` list creates no rule — GitHub stores nothing, the transform returns `false`, and the CR
re-applies forever (idempotent, never converges). It cannot be rejected at admission until oasgen passes
cross-field validation through ([oasgen-provider#396](https://github.com/krateo-platformops/oasgen-provider/issues/396),
the same blocker as the BranchProtection `checks` form); the asset and usage docs tell authors to set
`prevent_self_review` only with a non-empty `reviewers` list. The `User` reviewer path is verified live;
the `Team` path is modelled identically but was not live-tested (the test org had no teams).

No oasgen-immutable RD field changed (the 7 are byte-identical); the three were already in the PUT body,
so the generated spec is unchanged. Offline-validated: helm lint, 32/32 render, drift-invariants,
preflight-refs, oasgen CRD render (0 errors, no anyOf choke), and a gojq unit suite (no-rules / wait-only
/ reviewers User+Team unsorted / both / branch_policy / absent) with convergence and sort-matters checks.

## 2026-11-04 — release 0.7.2 (appVersion 0.1.8): all 23 ruleset rule types, shared release workflow

Rolls up the three PRs merged since **0.7.1** (#31–#33). `appVersion` moves `0.1.7` → `0.1.8` because
the trimmed OpenAPI **assets** changed in #32 (the two ruleset assets). The chart `version` is still the
release tag. No new kinds; the count stays **32**.

- **#32: the remaining 8 ruleset rule types** (`RepoRuleset`/`OrgRuleset`). Modelled types go **15 → 23**,
  so a rule added in the GitHub UI is no longer deleted for being inexpressible. Six were verified live on
  a Team-plan org. `workflows` and `license_compliance_scanning` are modelled but `422`-rejected there,
  which shows up as `Synced=False` with GitHub's message. See the dated entry below.
- **#31: samples stop enabling verbose request logging.** It was docs-only; the rendered chart does not change.
- **#33: releases go through the org-wide `release-oci` workflow.** From this release on, each published
  chart carries OCI provenance annotations (`org.opencontainers.image.revision` = the release commit). A
  published version can no longer be replaced: re-publishing it with different contents is refused, and
  identical contents are skipped. Release tags must be on `main`. A dry run against the already-published
  0.7.1 was refused and pushed nothing, and its digest is unchanged.

Upgrade notes for this roll:

- **Plain `helm upgrade` from 0.7.1, no migration.** No file under `chart/templates/` changed since the
  `0.7.1` tag, so all 32 `RestDefinition`s are byte-identical. None of the oasgen-immutable fields
  (`kind`, `identifiers`, `configurationFields`, `excludedSpecFields`, `resourceGroup`,
  `additionalStatusFields`, `includedSpecFields`) moved, and the pre-roll gate in
  [upgrading](./upgrading.md) is a no-op.
- **Two CRDs regenerate.** Only the `RepoRuleset`/`OrgRuleset` OpenAPI documents changed, so oasgen
  regenerates those two CRDs with a 23-value rule `type` enum. The change is additive: every CR valid on 0.7.1 stays valid.
- **Ruleset CRs now own every rule type.** A rule that exists on GitHub but is not listed in the CR is now
  reverted on the next update, like any other declarative field. Before #32, a rule of an unmodelled type
  was deleted because the CR could not express it. In both cases the CR's `rules` list is the whole truth,
  so list every rule you want kept.

## 2026-11-04 — feat: model the remaining 8 ruleset rule types (all 23 now modelled)

Added the last eight `RepoRuleset`/`OrgRuleset` rule types to both assets, so the union now
covers **all 23** of GitHub's rule types (was 15 after #27): `workflows`, `code_scanning`,
`copilot_code_review`, `license_compliance_scanning`, and the four push-target rules
`file_path_restriction`, `max_file_path_length`, `file_extension_restriction`, `max_file_size`.
Parameters were taken from GitHub's current REST `repository-rule` schema (docs.github.com/rest/repos/rules),
not from memory: `workflows` → `workflows[]` (each `repository_id`+`path` required, `ref`/`sha`
optional) + optional `do_not_enforce_on_create`; `code_scanning` → `code_scanning_tools[]` (each
`tool` + `security_alerts_threshold` ∈ {none,critical,high_or_higher,medium_or_higher,all} +
`alerts_threshold` ∈ {none,errors,errors_and_warnings,all}); `copilot_code_review` →
`review_on_push`, `review_draft_pull_requests` (both optional); `license_compliance_scanning` →
parameterless; push rules → `restricted_file_paths`/`ignored_file_paths`,
`restricted_file_extensions`, `max_file_path_length`, `max_file_size`. Added to the same flat
`{type, parameters}` union as the existing 15 (oasgen drops `oneOf` at generation —
`libopenapi_adapter.go` — so GitHub remains the authority that `422`s an illegal key for a type).
Purely additive; the 15 existing types keep an identical shape. Schema-only change: no RD file was
touched, so none of the seven oasgen-immutable #290 fields moved.

With the gap closed, `RepoRuleset`/`OrgRuleset` `rules` leaves the whole-value **data-loss**
capability-gap class (a UI-added rule is now simply reverted, declarative-by-design) and moves to
that class in `docs/configuration.md`. Usage constraints documented: a `merge_queue` rule's ruleset
needs a concrete ref; the four push rules require `target: push`; `workflows`/`code_scanning` take
hand-supplied identifiers.

Validation: `helm lint` + render (32 RestDefinitions + 32 ConfigMaps); `hack/assert-drift-invariants.py`
and `hack/preflight-refs.py` pass; the generated `RepoRuleset`/`OrgRuleset` CRDs (rendered with
`oasgen-render` 0.50.0) now expose a 23-value `type` enum and accept one valid CR per new type
(including the nested `required` on `workflows[]`/`code_scanning_tools[]`), while rejecting bad-enum,
wrong-type, missing-nested-required, unknown-type and missing-`type` samples.

Live round-trip (2026-11-04, private throwaway repos on a **Team-plan** org, deleted afterwards):
**six of the eight verified** — `code_scanning` (`CodeQL`/`high_or_higher`/`errors`) and
`copilot_code_review` on a branch ruleset; all four push rules on a `push` ruleset — order preserved
and casing verbatim (`file_extension_restriction` kept `*.ZIP` exactly). `file_path_restriction` and
`max_file_size` carry an optional `ignored_file_paths` that GitHub echoes as `[]` when omitted;
harmless, as the comparison walks only CR-declared keys. The other **two were `422`-rejected** on that
org's repository rulesets and could not round-trip there: `workflows` → `Invalid rule 'workflows':
Invalid parameter workflows: Workflow error at index 0:` (empty reason, seen even with a real
`.github/workflows/ci.yml` supplying a valid `repository_id`/`path`/`ref`/`sha`) and
`license_compliance_scanning` → `Invalid rule 'license_compliance_scanning':` (empty reason). Both
stay modelled: they are in GitHub's REST schema and a `422` is a loud failure (`Synced=False` with the
message), not a silent drop. Not verified on Enterprise or at org level. (The branch-protection set,
`merge_queue` and the pattern rules were live-verified earlier, on 2026-11-03.)

Dropped the `krateo.io/connector-verbose: "true"` annotation from all 32 samples under
`chart/samples/` (docs only; no chart value or rendered RestDefinition/ConfigMap changes).

With the annotation on, rest-dynamic-controller dumps every request *including the body* and
every response to the pod log (`httputil.DumpRequestOut(req, true)` at
`go/rest-dynamic-controller/internal/tools/client/restclient.go:1185`, oasgen-provider tag
0.50.0). Redaction covers only `secretRef`-resolved values (`RedactValues`, :1179-1189, :1276)
and credential *header* names (`credentialHeaderRe`, :1289-1348); body redaction is deliberately
absent (:114). This chart uses no `secretRef`, so a copied-as-is sample had every spec body value
logged in cleartext — most dangerously a `RepoWebhook`/`OrgWebhook` `spec.config.secret` (the
HMAC key, sent on create/update), but also `RepoContent` file content and anything else in the
spec. Pod logs are typically readable more widely than the CR. People copy samples into
production, so shipping the annotation on by default leaked the webhook secret to the RDC pod log.

Verbose is now documented in [usage](./usage.md#verify) and [examples](./examples.md) as an
opt-in debug aid only: enable it briefly, on a single non-sensitive CR, and never on a webhook
CR that carries a secret. No functional change to any kind.

## 2026-11-03 — release 0.7.1 (appVersion 0.1.7): ruleset + branch-protection modelling, #386 fix

Rolls up the five PRs merged since **0.7.0** (#25–#29). `appVersion` moves `0.1.6` → `0.1.7` because
the trimmed OpenAPI **assets** (the mapping that `appVersion` tracks) changed substantively in three of
them; the chart `version` is still the release tag. No new kinds — the count stays **32**.

- **#27 — `merge_queue` and five `*_pattern` ruleset rules** (`RepoRuleset`/`OrgRuleset`): modelled rule
  types go **9 → 15**, closing six of the fourteen whole-value data-loss gaps. Purely additive to the
  `{type, parameters}` union; the nine existing types keep an identical shape.
- **#28 — `BranchProtection` review `dismissal_restrictions` and `bypass_pull_request_allowances`**:
  two review sub-controls the CR could not previously express, normalized GET-object → PUT-string-list by
  the existing whole-document `responseTransform`. `required_status_checks` is byte-identical to main; the
  `checks` form is still held pending oasgen-provider#396.
- **#29 — `Repository`/`UserRepository` get+update keyed on `status.name`** (oasgen-provider#386): fixes
  the re-create loop when GitHub normalises a repo name on create (e.g. `my repo` → `my-repo`). The
  mapping changes only the path parameter, not the compare set, so it cannot trigger a rename-back PATCH.
- **#25, #26 — docs only**: the "every parameter becomes a spec field" correction and the whole-value
  update-semantics / "what a CR owns" sections. No YAML value changed in either (asset edits in #25 were
  comment-only).

Each change has its own dated entry below with full mechanics. Upgrade notes for this roll:

- **Plain `helm upgrade` from 0.7.0 — no migration.** A field-by-field diff of every one of the 32
  `RestDefinition`s between the `0.7.0` tag and this release shows **zero** change to any
  oasgen-immutable surface: `kind`, `identifiers`, `configurationFields`, `excludedSpecFields` and
  `resourceGroup` are byte-identical, and `additionalStatusFields` / `includedSpecFields` are unchanged
  (not even appended). So no RestDefinition crosses an immutable field and the pre-roll gate in
  [upgrading](./upgrading.md) is a no-op here.
- **Existing `Repository`/`UserRepository` CRs want `status.name`.** The #386 fix falls back to
  `spec.name` only until `status.name` is set, then addresses the GitHub-assigned name. Every one of the
  15 `Repository` CRs on our integration cluster already carries `status.name` (equal to `spec.name`), so the roll is a
  no-op for them; a CR whose status was wiped simply re-observes once and repopulates it.
- **`BranchProtection` clear-semantics.** **Omitting** `dismissal_restrictions` or
  `bypass_pull_request_allowances` from the review object leaves whatever actors are set on GitHub in
  place — these two nested lists are not part of the wholesale replace. To **clear** them, send explicit
  empty `users` / `teams` / `apps` lists.
- **`merge_queue` needs a concrete ref.** A `merge_queue` rule `422`s with *"Wildcard ref names are not
  supported when merge queue is enabled"* when the ruleset's `conditions.ref_name` is a wildcard such as
  `~ALL`; target a concrete ref (e.g. `refs/heads/main`).

## 2026-11-03 — feat(branchprotection): model review dismissal_restrictions and bypass_pull_request_allowances

Modelled two `BranchProtection` sub-controls the CR previously could not express, additively:
`required_pull_request_reviews.dismissal_restrictions` and `.bypass_pull_request_allowances`
(`{users, teams, apps}`). GitHub returns these as user/team/app **objects** on GET but takes login/slug
**strings** on PUT, so the whole-document `responseTransform` normalizes them to sorted string lists
exactly as it already does for top-level `restrictions` — each guarded with the
`if x == null then null else … end` form, never `//` on an already-normalized value, so a jq runtime
error still fails the reconcile. No request-side change (the whole review object is already forwarded);
both requestTransforms stay byte-identical to main.

The `required_status_checks` `checks` (context + `app_id`) form was investigated and **held**, not
shipped. `checks` and `contexts` are two representations of one list GitHub keeps derived from each
other, so a CR that set both would drift-loop — and that misconfiguration cannot be rejected at
admission because oasgen carries no `oneOf`/`not`/`x-kubernetes-validations` from the asset into the
generated CRD (verified against the 0.43.0 renderer and oasgen source: `libopenapi_adapter.go` reads
only `allOf`, the domain `Schema` type has no `OneOf`/`Not`/`XValidations`). It will be added once
oasgen supports admission-time cross-field validation (CEL passthrough requested in
[oasgen-provider#396](https://github.com/krateo-platformops/oasgen-provider/issues/396)).
Status checks remain managed through `contexts`, exactly as before.

Verified live on 2026-11-03 (public org-repo round-trip): dismissal/bypass users round-trip case-exact,
and — a correction to the earlier assumption — **omitting** `dismissal_restrictions` /
`bypass_pull_request_allowances` from the review object does **not** clear previously-set actors (these
two nested lists are not part of the wholesale replace); a CR clears them with explicit empty
`users`/`teams`/`apps`. No oasgen-immutable field changed, and `required_status_checks` is byte-identical
to main; a CR that sets neither new field produces a byte-identical request body and an identical drift
outcome. This moves the two review sub-restrictions out of the data-loss class in the 2026-11-02 "what a
CR owns" section; the `checks` form stays in it, flagged as held.
## 2026-11-03 — fix: Repository/UserRepository key get+update on status.name (oasgen #386)

`Repository` and `UserRepository` keyed the get/update path parameter `name` on `spec.name`.
GitHub normalises a disallowed character in a repo name on create — `POST` body `name: "my repo"`
creates the repo `my-repo` — so a `GET /repos/{org}/my%20repo` by `spec.name` 404s **while the repo
exists**. `rest-dynamic-controller` reads a present-but-404 key as "does not exist" and re-creates,
GitHub answers 422 "name already exists", and the reconcile loops forever (oasgen-provider
[#386](https://github.com/krateo-platformops/oasgen-provider/issues/386)).

Fixed by the `Team` model: get and update now map `inPath: name` ← `status.name` (the name GitHub
actually assigned, already captured because `name` is the identifier). `Repository` uses
`fieldMapping`, `UserRepository` extends its existing `requestFieldMapping` (alongside
`owner` ← `status.owner.login`). Mechanics, traced against rest-dynamic-controller 0.43.0 (the
cluster version) and HEAD:

- **No PATCH loop.** The mapping only changes the path parameter, not the drift comparison. `name`
  is deliberately out of the PATCH body (the 0.2.2 decision), so it is not in the `updatable`
  compare set; `spec.name "my repo"` is never compared against the observed `my-repo`, so tracking
  the real name never triggers a rename-back PATCH. This was the main risk to rule out, and it is
  why the fix is the status-keying alone — no admission `pattern` and no change to the compare set.
- **Pre-create** `status.name` is absent, so the parameter falls back to `spec.name` and the `GET`
  404s correctly (the repo does not exist yet) → one create → `status.name` set → every later
  observe addresses the assigned name. `UserRepository`'s findby is unchanged and still recovers a
  lost/pre-create status.
- **Out-of-band rename** now converges: the redirect-following `GET` reports the new name,
  `status.name` tracks it, the next observe addresses it directly, and the old-name-reused
  wrong-bind goes away.

No change to `identifiers`, `excludedSpecFields`, `additionalStatusFields`, `compareScope`,
`configurationFields` or `resourceGroup` (immutable / append-only surfaces untouched). All 15
`Repository` CRs on our integration cluster already carry `status.name` equal to `spec.name`, so the roll is a
no-op for them. `hack/assert-drift-invariants.py` gains a presence assertion that both verbs keep
the `status.name` mapping, so removing it (which silently re-opens #386) now fails the `lint`
workflow.

## 2026-11-03 — feat: model merge_queue and the five pattern ruleset rules

**The claimed "collision" was not real.** The `RepoRuleset`/`OrgRuleset` asset comment had omitted
the five pattern rules because their `name`/`pattern` parameter keys "would collide with the
ruleset's own name inside a union `parameters` object". Checked against the oasgen-provider monorepo
at tag **0.43.0** (what clusters run) and current `main`: there is no such collision. oasgen's ONLY
name-merge logic is `addParametersToSpec` in `internal/tools/oas2jsonschema/spec_builder.go`
(`propertyExists`/`propertyNamed`, #108/#257): it reconciles a **root-level** request-body property
against a **path/query/header parameter** of the same name (e.g. `ruleset_id`, `owner`, `org`). It
iterates only the root `schema.Properties`, never nested body keys, and never merges body against
body. The pattern keys live at `rules[].parameters.{name,pattern}`, two levels below the top-level
ruleset `name`, so that merge cannot reach them; and a property literally named `pattern` is read
from the `properties` map by its key (`libopenapi_adapter.go`), a different field from the `pattern`
validation keyword. Proven by generating the CRD and validating CRs (below), where the pattern
`name`/`pattern` coexist with the top-level `name` with no error. The misleading comment was replaced
with this explanation.

With the collision disproved, six of the fourteen rule-type capability gaps the 2026-11-02
whole-value audit flagged as **data loss** (a rule type a CR cannot express is deleted on reconcile,
because the PUT re-sends the whole `rules` array) are now closed: `merge_queue` and the five pattern
rules `commit_message_pattern`, `commit_author_email_pattern`, `committer_email_pattern`,
`branch_name_pattern`, `tag_name_pattern`. They were added to the existing `{type, parameters}`
union, every key optional, with each type's GitHub-required set documented — **purely additive**, so
the nine existing types keep an identical shape. Modelled rule types go from 9 to 15; eight remain
unmodelled by design — the four product-reference rules (`workflows`, `code_scanning`,
`license_compliance_scanning`, `copilot_code_review`, which key other GitHub products by IDs this
provider cannot resolve) and the four Enterprise-only push-target rules (`file_path_restriction`,
`max_file_path_length`, `file_extension_restriction`, `max_file_size`).

**Round-trip — verified live.** Captured 2026-11-03 on a throwaway public repo
(`krateo-blueprints/kog-rt-20261103`, deleted and confirmed gone at the end). A branch-target ruleset
carrying five of the new types plus two controls, and a separate tag-target ruleset for
`tag_name_pattern`, were POSTed, GET back, and PUT a second time. Results: the `rules` array came back
in the **exact submit order** (the central positional-comparison risk did not materialise); enum
casing was **verbatim** (`merge_method: SQUASH`, `grouping_strategy: HEADGREEN`, operators
`regex`/`ends_with`/`contains`/`starts_with`) and pattern strings were stored exactly as sent,
regex escapes included (`^(JIRA-[0-9]+):\s.+`, `^v[0-9]+\.[0-9]+\.[0-9]+$`); the keys GitHub adds for
omitted optional fields (a pattern rule's `negate: false` and empty `name`; pull_request's
response-only `required_reviewers`/`dismissal_restriction`) were **skipped** by the comparator, which
iterates only the keys the CR declares and skips any response-only key
(`krateo-rest-dynamic-controller internal/tools/comparison/comparison.go:43`, the `for key, value :=
range mg` loop over the CR map, with response-only keys skipped at `:47-53`); and a second PUT+GET was
**byte-identical**. Zero drift across all six new types and the two controls. The five pattern rules
are **not** Enterprise-gated — they worked on a **Team-plan** org. One constraint surfaced: a
`merge_queue` rule `422`s (`Wildcard ref names are not supported when merge queue is enabled`) when the
ruleset's `conditions.ref_name` is a wildcard such as `~ALL`; it must target a concrete ref (e.g.
`refs/heads/main`). `compareScope: updatable` and the positional array comparison are unchanged.

Proof: `helm lint` + render (32 RestDefinitions + 32 ConfigMaps); `hack/assert-drift-invariants.py`
and `hack/preflight-refs.py` pass; strict server dry-run of both RestDefinitions on our integration cluster
accepted (never applied); the `RepoRuleset`/`OrgRuleset` CRDs generated with `oasgen-render` at tag
0.43.0 accept one valid CR per new rule type plus a `pull_request` regression control, and reject
wrong-typed, bad-enum, unknown-type and missing-`type` samples; field-by-field immutable-field diff
vs `origin/main` shows zero changes (`kind`, `identifiers`, `configurationFields`,
`excludedSpecFields`, `resourceGroup`, `additionalStatusFields`, `includedSpecFields` all unchanged).

## 2026-11-02 — docs: whole-value update semantics and what a CR owns

A whole-map overwrite audit of the chart established that `rest-dynamic-controller` assembles an
update/PUT body **by top-level spec key**, so every object/map/array spec field is sent **whole on
every update**. `compareScope` governs only what is *compared* (what can *trigger* an update), never
what is *sent* — so once an update fires, the complete value from spec goes on the wire, and where
GitHub replaces that value rather than merging it, anything present on GitHub but absent from the CR
is removed. Arrays are compared positionally, so an out-of-band element does not slip past — it
lengthens the array, reads as drift, and triggers the very replacing PUT that deletes it.

The audit classified every exposed object/array across the 32 kinds into: **data loss / capability
gap** (the 14 unmodelled `RepoRuleset`/`OrgRuleset` rule types; `BranchProtection`'s unmodelled
`dismissal_restrictions` / `bypass_pull_request_allowances` / `checks` app_id form; webhook
`config` keys `token`/`digest`/`username`/`password`), **silent** (webhook `config.secret` — cleared
on any config PATCH if set out-of-band, and masked on read, the most important case; `Environment`'s
write-only `reviewers` / `wait_timer` / `prevent_self_review`), and **declarative by design** (the
rest, where the CR can express the value and a revert is normal Kubernetes behaviour). This is
documented in a new `docs/configuration.md` section, with a webhook-secret guidance block (the CR is
authoritative for the secret; why it is not yet sourced from a `Secret` — the `secretRef` resolver is
all-or-nothing, so an upstream absent-guard is needed first, tracked in
[oasgen-provider#383](https://github.com/krateo-platformops/oasgen-provider/issues/383) but held until a
constraint on which Secrets a resolver may read is designed, before an
optional `config.secretRef` can be added additively), and pointers from `docs/api.md`, `docs/usage.md` and the six affected
`rd-<kind>.yaml` assets.

The audit was prompted by the openstack-ironic-operator-kog session's finding that a partial
`spec.extra` deleted previously-set Ironic keys — the same whole-value replace hazard, in a different
provider. The webhook-`config.secret` clearing specifically is MED-HIGH confidence (GitHub's
wholesale-replace config model plus the asset authors' statement), **not** live-verified. Docs and
comments only — **no YAML value was added, removed, reordered or changed.** Proof: `helm template` of
`origin/main` and this branch parsed to **identical** objects across all 64 rendered documents (32
RestDefinitions + 32 ConfigMaps, the embedded asset YAML re-parsed); `helm lint`,
`hack/assert-drift-invariants.py` and `hack/preflight-refs.py` all pass.

## 2026-11-02 — docs: correct the "every parameter becomes a spec field" claim

> **Superseded.** This entry over-corrected: see the 2026-11-05 entry. Parameters do merge from every
> verb, and the five `UserRepository` and two `Collaborator` findby exclusions it calls redundant are
> load-bearing. Kept as written because the log is history.

Several comments and docs stated that **every OAS parameter of every verb** becomes a CR spec
field, and framed each `excludedSpecFields` entry as what keeps a parameter out of the CRD. That is
wrong. oasgen-provider builds a CRD's `spec` from the **create operation alone** — its request body
plus the create operation's own path/query parameters (`getBaseSchemaForSpec` hardcodes the create
action). A parameter that appears only on the other verbs is therefore never a spec field in the
first place.

Measured on our integration cluster's live CRDs: the get/update/delete-only path parameters listed in
`excludedSpecFields` (`pull_number`, `hook_id`, `autolink_id`, `ruleset_id`, `key_id`,
`branch_policy_id`, `issue_number`, `milestone_number`, `release_id`, `deployment_id`,
`runner_group_id`, `configuration_id`, `team_slug`) — plus `RepoContent`'s `ref` and
`UserRepository`'s `owner` — are **absent** from `spec.properties`/`spec.required`, and oasgen emits
`field '<x>' set in excludedSpecFields not found in schema` for each. So those entries, and the
findby `queries` parameters (`Collaborator`'s `affiliation`/`per_page`, `UserRepository`'s
`affiliation`/`sort`/`direction`/`per_page`/`page`), are **redundant no-ops**. What actually fills a
non-create path parameter is either a same-named spec field the create operation already produced
(the real reason `Repository` renames its parameters to `org`/`name`) or a `requestFieldMapping` /
`fieldMapping` from `status`.

**Why the no-op entries stay.** `excludedSpecFields` is oasgen-immutable (#290); removing a redundant
entry would break upgrades on every existing cluster. Each such comment was reworded to say the entry
is retained for immutability, is a no-op because the field is not a create parameter, and records the
intent that the value is never author-supplied — **no `excludedSpecFields` entry (or any other YAML
value) was added, removed, reordered or changed.** Comments and prose only. Proof: `helm template`
of `origin/main` and this branch parsed to **identical** objects across all 64 rendered documents
(32 RestDefinitions + 32 ConfigMaps, the embedded asset YAML re-parsed), every raw textual difference
being a comment line; `helm lint`, `hack/assert-drift-invariants.py` and `hack/preflight-refs.py` all
pass.

## 2026-11-02 — `Collaborator` and `PullRequest` findby now paginate

Both findby verbs — `Collaborator` (`GET /repos/{owner}/{repo}/collaborators`) and `PullRequest`
(`GET /repos/{owner}/{repo}/pulls`) — read only the first page: they pinned `per_page=100` as a
static query and configured no pagination, on the now-stale belief that the controller's only
strategy was `continuationToken` (which re-sends a response header verbatim and cannot read GitHub's
Link header). The `pageNumber` strategy has in fact existed since **oasgen-provider 0.24.0** (#142),
under the chart's 0.38.0 floor.

Consequence of the old behaviour: a repository with **more than 100 PRs** could leave a created PR on
page 2 invisible to findby recovery, so the reconciler re-created it and GitHub wedged on 422 *"pull
request already exists"*; **more than 100 direct collaborators** made observe misread the grant.

**Fix.** Each findby gains a `pagination` block (`type: pageNumber`, `pagePath: page`,
`sizePath: per_page`, `pageSize: 100`, `maxPages: 50`) and drops the `per_page` static query — the
paginator now sets both `page` and `per_page` on the URL. End-of-collection is the **short-page** rule
(no `response` block): the Link-header signal is deliberately avoided because GitHub omits that header
on single-page results and a declared-but-absent header is reported as Indeterminate. Exhausting
`maxPages` is also Indeterminate, never not-found, so it can never cause a duplicate create
(50 × 100 = 5000 items before the walk gives up). The seven oasgen-immutable fields are unchanged on
both kinds; `page` is not declared as an OAS parameter (the paginator sets it directly), so
`excludedSpecFields` is untouched. (`UserRepository`'s findby, added in #23, already uses this same
`pageNumber` block — it is the source of the pattern.) Verified with `helm lint`/`template` (32 kinds),
the drift and preflight hacks, and a strict server dry-run against our integration cluster.

## 2026-10-31 — `UserRepository` added (user-owned repos, 32nd kind)

`UserRepository` closes the one remaining feature gap versus the legacy standalone `github-provider`: creating a repository under the **authenticated user** rather than an org. It is the user-owned sibling of `Repository` — a separate kind because a RestDefinition has exactly one create verb and cannot choose `POST /orgs/{org}/repos` vs `POST /user/repos` at runtime. `appVersion` → `0.1.6`; the chart is now **32 kinds**.

- Create is `POST /user/repos` (no path parameter — GitHub assigns the owner from the TOKEN). There is **no hand-set owner**: `owner` is excluded from the spec and read back into `status.owner.login`, which feeds the get/update path `/repos/{owner}/{name}`. Before that status exists, observe is a `findby` over `GET /user/repos` pinned to `affiliation=owner` (owned repos only, so names are unique), newest-first, walked with `pageNumber` pagination that ends on a short page — not the `Link` header, which GitHub omits entirely on single-page results and which would therefore read as Indeterminate. A same-name repo already in the token's account is adopted, not duplicated. This removes the failure a hand-set owner had: a mismatch created the repo in the token's account, then 404'd on observe and wedged on 422 "name already exists".
- **Identity is the token**: the repository lands in the account that owns the referenced Configuration's token, so the sample gives `UserRepository` its own Configuration (`github-user-config` / `gh-user-token`) instead of the shared org PAT.
- **No delete verb**, deliberately — deleting the CR orphans the repository, it does not destroy it, the same oasgen-provider #125 cascade-safety `Repository` takes.
- `name`, `private` and `visibility` are kept out of the PATCH body for the identical reasons documented for `Repository`: a compared `name` would let drift rename a live repo, and compared `private`/`visibility` would flip the exposure of repos that already exist. `compareScope: updatable` is load-bearing for the same reason.

Verified: `helm lint` clean; `helm template` renders 32 ConfigMaps + 32 RestDefinitions; `hack/assert-drift-invariants.py` (now asserting `UserRepository` too) and `hack/preflight-refs.py` pass; a server-side dry-run (`--validate=strict`) of both new RestDefinitions is admitted by our integration cluster (oasgen-provider 0.43.0).

## 2026-10-31 — `RepoContent` restored natively (31st kind)

`RepoContent` — the last git-write kind still out (`Repository` → `GitRef` → `RepoContent` per file →
`PullRequest`) — returns as a plain native `RestDefinition`, no proxy plugin, completing the git-write
restoration that `PullRequest` and `GitRef` began. `appVersion` → `0.1.5`; the chart is now **31 kinds**.

**How it is native** (full design in [design-repocontent](./design-repocontent.md)):

- The get verb relocates `spec.branch` onto GitHub's `?ref` query via a `fieldMapping` (the OAS
  parameter is declared `ref` and `excludedSpecFields`, so the CR expresses the branch once, and the
  PUT/DELETE bodies still take it as `branch`).
- A `responseTransform` on get strips GitHub's RFC-2045 line-wrapping from `content`, so a byte-identical
  file does not loop "update" forever — with a `del(.content)` guard for the `encoding: none` case GitHub
  returns for files ≥ 1 MB (leaving it would PUT a new commit every reconcile).
- `responseTransform`s on create/update lift GitHub's nested `content.{sha,path,html_url}` to the root, so
  `populateStatusFields` (root keys only) fills status after a write — without which a second quick spec
  edit would PUT sha-less.
- `requestTransform: del(.sha)` on create drops a stale `status.sha` (a create only ever runs against an
  absent file); update and delete auto-source `sha` from `status.sha`, so no pre-call read is needed — the
  reason this needs no `dependentLookups` the way `GitRef` did (oasgen-provider #120).

**Delete verb kept, deliberately.** Unlike `Repository` (which drops `delete` so the oasgen-provider #125
CRD cascade can never destroy a repo), `RepoContent` keeps its native delete — deleting the CR deletes the
file. A file is recoverable from git history and delete is the documented RepoContent lifecycle, but the
same cascade applies: dropping the RestDefinition or uninstalling the chart deletes every managed file.
A conscious trade, flagged in the design.

`compareScope` is left at the default `fullSpec`: the get response carries only `path`, `content` and an
optional `sha`, so the compared set is exactly `content` — the one thing the kind manages — and
`updatable` would derive the same set. It is the one non-`updatable` kind that *has* an update verb.

Verified: `helm template` renders **31 ConfigMaps + 31 RestDefinitions** with no error;
`hack/assert-drift-invariants.py` and `hack/preflight-refs.py` both pass.

## 2026-10-29 — `Deployment` kind renamed to `RepoDeployment` (fresh-install blocker, 0.6.0)

**A fresh install of any version carrying the `Deployment` kind cannot converge on oasgen-provider
≥ 0.32.0.** `kind: Deployment` in group `github.krateo.io` generates the plural `deployments`, which
`apps/v1` already serves; oasgen's shadowing guard ([krateo-platformops/oasgen-provider#200](https://github.com/krateo-platformops/oasgen-provider/issues/200),
since 0.32.0) **refuses to create** a CRD whose plural or singular collides with a built-in, so the
RestDefinition `…-deployment` stays `Creating`/`ReconcileError` and the whole chart never reaches
Ready. It had gone unnoticed because the guard only **warns** where the CRD already exists (our integration cluster
has had it for weeks, unaffected) — it bites only a FRESH cluster. Surfaced by the snowplow session on
a fresh install (installer 0.3.467, oasgen 0.39.0).

**Fix: rename the kind to `RepoDeployment`** (→ plural `repodeployments`, collision-free; matches the
chart's repo-scoped naming). Same GitHub repository Deployments API, same verbs. An authoritative
screen of all 30 kinds against a live cluster's non-CRD api-resources (plural **and** singular)
confirmed `Deployment` is the only collision; `DeploymentBranchPolicy` → `deploymentbranchpolicies` is
clear and is untouched. Files renamed `*-deployment.yaml` → `*-repodeployment.yaml`; `appVersion`
→ `0.1.4`.

**Fresh clusters: nothing to migrate** — the rename alone converges (no existing `deployments.github.krateo.io`
CRs).

**Existing clusters — the migration, and oasgen already guards the scary part.** The old kind has a
`DELETE` verb (`DELETE /repos/{owner}/{repo}/deployments/{id}`), so the fear was that a rename-upgrade
removes the old RestDefinition, oasgen drops `deployments.github.krateo.io`, the CRs cascade-delete and
their finalizers destroy the real GitHub deployment records. **oasgen refuses to let that happen:**
`deploy.Undeploy` (`go/oasgen-provider/.../deploy.go:437`) counts live instances **at the moment of the
destructive act** (not from a prior reconcile) and returns `ErrLiveInstances` if any exist; a **failed
LIST also refuses** ("'I could not count' must never read as 'there were none'"). So removing the old RD
on a populated cluster **blocks** — the RD sits in `Deleting`, and the CRD, its CRs and their external
resources all survive. There is no cascade to race and no timing window. Our integration cluster has **0** instances
(checked, clean); a mistaken roll to the demo cluster's two tenant children would **stall, not
destroy**.

**Annotation (`krateo.io/deletion-policy=orphan`), after four code-backed passes — don't rely on it.**
It is real and lives in **unstructured-runtime** (`pkg/meta`), it's a **managed-resource (CR) annotation**
(not a Composition one — which is why core-provider's grep of *their own* tree missed it), and RDC
**does** honour it: RDC links unstructured-runtime (v1.4.0), whose worker removes the finalizer when the
policy is orphan. (An interim pass wrongly concluded "RDC never calls `ShouldDelete`" — that grep was
against RDC's own tree, not its dependency: a false negative.) **But it is non-deterministic — it races.**
The worker removes the finalizer with **no early return**, so execution falls through to `handleDelete`,
which fetches the object first; if that fetch wins the apiserver reap, the external DELETE fires anyway
on the very pass that honoured the policy. So an orphan-annotated delete is a timing coin-flip. The
missing-early-return bug is tracked as **oasgen-provider#276** (fix belongs in unstructured-runtime). And
`krateo.io/management-policy: observe-delete` forces `ShouldDelete` true, silently defeating orphan. So
the annotation is NOT a dependable lever; the deterministic route below is.

Whether orphan governs a given CR at all comes down to **which finalizer that CR carries** — the worker
removes exactly `composition.krateo.io/finalizer` and nothing else. Measured on our integration cluster: **every
github.krateo.io CR carries exactly that finalizer** (confirmed on the 15 `Repository` and 17
`PullRequest` CRs; it is the only finalizer value present across the group). So for github-provider-kog
the annotation does govern our CRs (it is *not* inert — that was true of provider-runtime kinds like
`git.krateo.io/LocalResource`, which carry `finalizer.managedresource.krateo.io`, a different runtime's
finalizer the block can't touch), and the strip command below targets the correct name. `Deployment`
(now `RepoDeployment`) had 0 instances on our integration cluster, so a migration runbook must **check the finalizer on the
actual cluster being migrated** rather than assume — `kubectl get <kind>.github.krateo.io -A -o
jsonpath='{.items[*].metadata.finalizers}'`. (Meta-lesson from four wrong answers in one afternoon: each
came from pinning two of three axes and assuming the third — *which repo* the annotation lives in
[dependency, not core-provider's tree], *which runtime version* [rdc `unstructured-runtime` v1.4.0 vs cdc
v1.6.0], and *which finalizer the CR carries*.)

**Completing a rename migration on a populated cluster** (so the old RD can finally be removed) means
clearing the old-kind CRs **without firing their finalizers**. The hazard: reaching zero by *deleting*
the CRs is itself the destructive act — each delete fires `composition.krateo.io/finalizer` and the
external DELETE, hand-executing the cascade oasgen's guard would otherwise have blocked. Safe sequence
per CR — **finalizer off first, then delete**:

```
kubectl patch <kind>.<group> <name> -n <ns> --type merge -p '{"metadata":{"finalizers":null}}'
kubectl delete <kind>.<group> <name> -n <ns>
```

Better: adopt the instances onto the new kind, confirm it observes the same external objects, *then*
strip finalizers and remove the old ones. Scaling the RDC controller to 0 is **not** a substitute — the
CRs keep their finalizers, sit `Terminating`, and the CRD hangs with them. (The other teardown path —
Composition deleted/re-rendered → cdc `drainFinalizerBoundChildren`, which *escorts* the external DELETE
through by design, cdc #108 — is guarded by `helm.sh/resource-policy: keep` on the rendered objects; a
kind rename is not that path.)

github-provider-kog itself: 0.6.0 is safe on fresh clusters and on our integration cluster (0 instances).

**Rehearsed and verified (2026-10-29)** on a throwaway kind cluster (k8s **v1.36.1**, RDC
`rest-dynamic-controller:0.38.0`, digest `sha256:1f2cdf22305b6617b55596d5c8a2b0ccca8708f2e3f8a99f4dce3bed1d4e8146`)
against the real GitHub Deployments API, using the shipped `RepoDeployment` kind (the pre-rename
`Deployment` kind is itself refused by the #200 guard on 0.38.0 — a bonus re-confirmation). Every
`RepoDeployment` CR carried exactly `composition.krateo.io/finalizer` **even after a successful reconcile
that created a real deployment record**. Four delete arms, external DELETE read off the RDC request log
and confirmed by the record's fate on GitHub:

- **strip finalizer → delete:** no external DELETE, record survived.
- **control (sole finalizer intact, no orphan):** DELETE fired, record 404 — proving the null results are real.
- **`deletion-policy=orphan` + sole finalizer:** no DELETE, record survived (synchronous reap; no GET/DELETE in the log at all).
- **orphan + a second finalizer:** DELETE fired, record 404 — the log shows **GET then DELETE**, i.e. the object survived the governed-finalizer removal and the fall-through ran. Orphan is defeated by any second finalizer.

So the deterministic model holds (no race; **multiplicity** is the variable, not timing), and
strip-the-governed-finalizer-first is the verified-safe migration. Caveat worth keeping: a second
finalizer protects the local object only from **that** delete pass, not permanently — the two-finalizer
CR was reaped by a later pass once the other holder released, so "a second finalizer keeps it alive" is
half true.

**Verified runbook for the demo cluster roll** (when it eventually takes 0.6.0): (1) check which finalizer
the old-kind CRs carry on the *target* cluster — `kubectl get <kind>.github.krateo.io -A -o
jsonpath='{.items[*].metadata.finalizers}'`; (2) per CR, **strip the finalizer first, then delete** (the
two commands above) — never delete with it intact, never rely on `deletion-policy=orphan`; (3) only then
remove the old RestDefinition (oasgen's `deploy.go:437` blocks the CRD drop while instances exist, so a
premature RD removal just stalls — it does not cascade). Shared with the ironic-operator-kog session for
its identical `Node`→`nodes` rename against hardware.

## 2026-10-28 — `GitRef` restored natively: dependent lookups make a sha-less create work (30 kinds)

`GitRef` is back — the chart's 30th kind — and the plugin stays gone. The one blocker
[design-gitref §3.2/§4](./design-gitref.md) recorded as "NOT expressible" at 0.23.0, the pre-call
base-sha dependent read, shipped upstream as **dependent lookups** in **oasgen-provider 0.36.0**
([krateo-platformops/oasgen-provider#120](https://github.com/krateo-platformops/oasgen-provider/issues/120),
merged as #239). So the kind returns in the form the design ranked best and last: **Shape B +
dependent lookups**.

What shipped (`chart/assets/gitref.yaml`, `chart/templates/rd-gitref.yaml`):

- **Short-form `spec.ref`** (`heads/<branch>` / `tags/<tag>`), guarded by an OAS `pattern:
  '^(heads|tags)/.+'` so a full `refs/...` form is rejected at admission instead of looping
  create→422. The create verb's `requestTransform` adds the `refs/` prefix the POST body wants;
  create/get/update carry a `responseTransform` (`ltrimstr("refs/")`) so `status.ref` never flaps.
- **`spec.sha` is OPTIONAL.** A two-step `dependentLookups` chain (repo → `default_branch` → that
  branch's `git/ref/{ref}` → `object.sha`) fills the create body's `sha` **only when the CR omits
  it** (`when.customResourceFieldAbsent: spec.sha`); an explicit `spec.sha` wins and skips the
  lookups. This is exactly what the retired plugin's `createGitRef` did, now native.
- **Branch-creation semantics (§3.3):** `compareScope: identifiersAndStatus` projects the compared
  set to `{ref}`, so the base `sha` is excluded structurally and can never drive a branch-rewinding
  PATCH; the head commit is read-only under `status.object.sha`.

Chart requirement bumped to **oasgen-provider ≥ 0.38.0** (0.38.0 is where the `GitRef` pattern admission guard reaches the CRD; dependent lookups landed in 0.36.0 and are load-bearing).
appVersion → `0.1.3`. `RepoContent` is still out; nothing in the active publish path needs `GitRef`
(the frontend defaults to `BuilderPublish` over `git-provider`), so this is parity/completeness —
"the knowledge outlives the code" — not a revived dependency.

## 2026-10-19 — `PullRequest` group-B recovery: a findby keyed on head/base (#14 closed)

The other half of #14 is now fixable, because the upstream dependency shipped. The controller
normalizes each findby list item with the verb's own `responseTransform` **before** matching
([krateo-platformops/oasgen-provider#145](https://github.com/krateo-platformops/oasgen-provider/issues/145),
merged via PR #155, released in **oasgen-provider >= 0.25.0**) — the exact change §8.2 said it would
take. So `PullRequest` identity moves to **`identifiers: [head, base]`** (`identifiersMatchPolicy: AND`)
and a **`findby`** verb (`GET /repos/{owner}/{repo}/pulls`, `state=all`, `per_page=100`) is added.

A CR created without a `status.number` (the group-B case: a 422 "already exists", an async/no-body
create) now recovers on its next reconcile — observe finds no number, runs the findby, matches the PR
by head/base, and populates `status` (number included, so later reconciles use `get` and
`merged`/`merged_at` start reporting). Group A (number present) is unchanged: it still observes via
`get`; identifiers drive findby MATCHING only, not the get path.

Mechanics worth noting: moving identity to head/base is **not** a breaking CRD change —
`IncludeIdentifiersInSpec` is off by default so identifiers are not in the spec schema; they are
appended to the (additive) status schema, so `head`/`base` now appear in `status` as strings. That
forced the `head`/`base` object→string `responseTransform` onto **all four** verbs (create, get,
update, findby), since status is written from every response and only the producing verb's transform
runs — the four copies are byte-identical by necessity. `head`/`base` are declared `string` in
`assets/pullrequest.yaml` so the status projection types them. Chart now requires
**oasgen-provider >= 0.25.0** (load-bearing: on an older controller the findby match cannot succeed
and observe would re-create). `appVersion` → `0.1.2`.

## 2026-09-28 — `PullRequest` reports `merged` and `merged_at`; the group-B findby gap, documented (#14)

`PullRequest.status` gains **`merged`** (a plain boolean) and **`merged_at`** (an RFC3339 string, null
until merged), both via `additionalStatusFields`. `state` collapses
a merged and a closed-but-unmerged PR into the single value `closed`; GitHub reports the difference
only through `merged`, and nothing read it, so the publish chain could not tell an accepted change from
a rejected one without inferring "closed?"; `merged_at` carries when it merged. Both are safe where
`head`/`base` are not (scalars in all three responses, never spec fields, so they never enter drift),
and `merged` was the option [design-pullrequest §6 note 7](./design-pullrequest.md) already flagged as safe.
Both populate only while the CR keeps being re-observed (the get verb repopulates them each reconcile).
`appVersion` → `0.1.1` (mapping revision).

The other half of #14 — a CR that never recorded `status.number` can never be re-observed — is **not**
fixable in a RestDefinition, and [design-pullrequest §8](./design-pullrequest.md) now records why: the
controller (`217ccd0`) matches raw findby list items *before* the `head`/`base` `responseTransform`
runs, so a findby keyed on head/base can never match (object in the list, string in the spec). A
correct findby needs the controller to normalize items before matching — the change the
`isInResource` `TODO` anticipates, filed as
[krateo-platformops/oasgen-provider#145](https://github.com/krateo-platformops/oasgen-provider/issues/145).
Left for that upstream change rather than papered over with a fragile title-keyed findby that would
fall below this chart's correctness bar.

## 2026-09-17 — `Repository` exposure is create-only, and can no longer be flipped by a reconcile

`private` and `visibility` are out of the PATCH body, so they leave the `updatable` compare set.
Changing a repository's exposure is no longer something drift reconciliation can decide to do.

**Caught before it shipped, not after.** `portal#227` flips `builder-publish`'s destination repos
from private to public, on sound reasoning: a GHCR package inherits the visibility of the repo that
published it, and there is no API to change org container-package visibility afterwards, so a
private destination publishes a chart nobody outside the org can install. Its PR body said
*"existing ones keep their visibility."* That was not true. `builder-publish` renders a `Repository`
on every publish (`{{- if .Values.repository.create }}`, default `create: true`) with
`private: {{ .Values.repository.private }}`, and core-provider's default `UpgradePolicy` is
`Automatic` — so flipping the values default re-renders every live `Repository` CR, the GET echoes
the real visibility, the difference reads as drift, and the PATCH goes out against repositories
nobody was asked about. `portal#227`'s own table names a currently-private repo. That PR is on hold
behind this change.

The asymmetry is what makes this different from ordinary drift. For nearly every field,
"reconcile the CR back onto reality" is exactly right. For an exposure control it inverts the safe
default, and it inverts it in the direction that has no undo: a repository that was public for one
reconcile stays forked, cloned, cached and search-indexed after it is made private again. Which
repositories are public is a decision their owner makes, not one a chart version bump makes for
them.

`visibility` goes with `private` although #11 only names `private`. It is the same field by another
name in the same two bodies, GitHub echoes it on every GET, and it is the *more* likely re-entry
path — the product direction behind `portal#227` is a publish form offering repository visibility
and package visibility as independent choices. Fixing one and leaving the other would have left the
hazard fully live.

Three things this change is careful about:

- **It stops them being SENT, not merely compared.** The outgoing request body is filtered to the
  fields the operation declares (`processFields` in rest-dynamic-controller's `builder.go`), so a
  PATCH triggered by `description` drift now carries no visibility field at all. GitHub's PATCH is
  partial, so omitting it leaves the repository alone. There is no residual path by which a
  reconcile touches exposure.
- **The CRD does not change.** oasgen-provider builds the spec schema from the CREATE body plus
  path/query params only (`getBaseSchemaForSpec` hardcodes the create action), never from the
  update body. `spec.private` and `spec.visibility` still exist and are still honoured at create.
  Generated before and after the edit, the spec schema is byte-identical: no migration, no CR
  rewrite, no immutability problem. Create-only is cheap here precisely because of that.
- **`compareScope: updatable` is now LOAD-BEARING on this kind.** It was defensive until today and
  this repo said so, in a comment and in three doc pages. It no longer is: GitHub echoes `private`
  and `visibility` on every GET, so the default `fullSpec` compares every echoed spec key
  regardless of the PATCH body and would restore the hazard in full. Setting `Repository` back to
  `fullSpec`, or simply deleting the line, is the same regression as re-adding the fields — with
  no error, no condition and nothing failing.

That last point is why this change also adds `hack/assert-drift-invariants.py`, run by the `lint`
workflow. The guarantee here lives entirely in two absences and one word, in two different files,
and nothing in the CRD or the RestDefinition schema records it. The script asserts that `name`,
`private` and `visibility` are absent from the PATCH body, that `private` and `visibility` are
still present in the create body (a create-only field that leaves the create body stops being
settable at all), and that `Repository` still declares `compareScope: updatable`. It covers the
0.2.2 rename fix too, which was equally unguarded.

**Status changes on existing CRs, expected and not a convergence.** Any live `Repository` whose
`spec.private` disagreed with the real repository was reporting `Unavailable` with
`Resource is not up-to-date due to …private…`. After this it reports `Available` *without*
converging — the divergence is now ignored rather than fixed. Enumerate those CRs before rolling so
nobody reads the status flip as the fix having changed something on GitHub.

One upstream coupling worth recording, because nothing here would notice it breaking: this fix
depends on oasgen-provider continuing to build the spec from the create body alone, and on
rest-dynamic-controller continuing to derive `updatable` from the update body. If either ever
unions create and update, the behaviour changes with no edit to this chart.

Verified: the drift-compare set and the PATCH request body were computed by
rest-dynamic-controller's own `UpdatableBodyPaths`/`RequestedBody` against this asset, before and
after. Before — 9 compared fields, `private` and `visibility` both compared and both sent. After —
7 compared fields (`archived`, `default_branch`, `description`, `has_issues`, `has_projects`,
`has_wiki`, `homepage`), `private` and `visibility` neither compared nor sent, both still in the
11-field create body. The CRD spec schema was generated through oasgen-provider 0.23.1's
`BuildSpecSchema` from both versions of the asset and is byte-identical, 13 properties including
`private` and `visibility`. `helm lint` clean; the chart renders 29 ConfigMaps + 29
RestDefinitions. No live GitHub round trip — the create/flip/observe sequence in #11 is a bench
step, not something this repo can run.

## 2026-09-15 — `PullRequest` comes back, natively

`PullRequest` returns as the **29th kind**, and it returns without the plugin that carried it
before. The chart renders 29 ConfigMaps + 29 RestDefinitions and still ships **no runtime
component**: no Deployment, no Service, no image, no proxy.

One field does the work the plugin's `getPullRequest` handler used to do. GitHub returns
`head`/`base` as objects (`{ref,label,sha,repo,user}`) while `spec.head`/`spec.base` are the
branch strings the create body carried; compared raw they read as permanent drift, and the PATCH
cannot fix either — `head` is not even in the PATCH body. A `responseTransform` on the get verb
rewrites them back into the CR domain once, before status population and drift comparison:

```jq
. as $r
| ((($r.head | type) == "object") and (($r.base | type) == "object")
   and ((($r.head.repo.full_name) // "") != (($r.base.repo.full_name) // ""))) as $cross
| (if (.head | type) == "object" then .head = (if $cross then .head.label else .head.ref end) else . end)
| (if (.base | type) == "object" then .base = .base.ref else . end)
```

It is **better than the plugin it replaces**: `flattenPRRefs` always took `obj["ref"]`, so a PR
opened from a fork — whose `spec.head` must be written `"owner:branch"` — flattened to the bare
branch and drifted anyway. The cross-repo branch fixes that.

`compareScope: updatable` ships with it, and is load-bearing rather than cosmetic. The kind
previously shipped `fullSpec`, which also compares `draft` and `maintainer_can_modify` — both in
the create body, both echoed by the GET, neither in the PATCH body. That was a latent defect
independent of the plugin: mark a draft PR "ready for review" in the UI and a `draft: true` CR
drifts forever. `identifiersAndStatus` was rejected outright — it would project the spec onto
`number`/`html_url`/`state`, none of which are spec fields, leaving an empty set that compares
equal unconditionally.

No delete verb, the same shape as `Issue` and for the same reason: GitHub's REST API cannot delete
a pull request. Unlike `Issue`, this kind cannot close one from its spec either — `state` lives in
the PATCH body only, and the CRD spec is built from the create body plus path/query parameters.
Merge or close the PR on GitHub, then delete the CR.

The compareScope tally moves to 24 updatable, 2 unset, 1 explicit `fullSpec`,
2 `identifiersAndStatus` = 29.

Verified: `helm lint` clean; the chart renders exactly 29 ConfigMaps + 29 RestDefinitions and
nothing else, with zero plugin references and no per-operation `servers` override anywhere in the
rendered OAS; all 58 objects accepted by the **deployed** `restdefinitions.ogen.krateo.io` CRD at
oasgen-provider 0.23.0 on our integration cluster via `kubectl apply --dry-run=server`, confirmed absent after.
The transform was run under **gojq 0.12.19** — the engine in rest-dynamic-controller's `go.mod`,
not `jq` — over all six cases in the design document, three passes each: every one idempotent,
the live `octocat/Hello-World#2846` cross-repo body 48 keys in and 48 keys out, and the naive
`.head.ref // .head` form failing on pass 2 exactly as predicted (`expected an object but got:
string`). `GitRef` and `RepoContent` stay out; their design documents remain proposals.

This kind has still never reconciled against GitHub. Verified by inspection, schema validation and
engine-level replay, not by running.

## 2026-09-09 — 31 kinds become 28, and the plugin goes with them

`GitRef`, `RepoContent` and `PullRequest` are **deleted**, and the companion proxy plugin
is deleted with them. The chart is now **28 kinds and 100% native**: it renders 28
ConfigMaps + 28 RestDefinitions and nothing else — no Deployment, no Service, no image, no
proxy, and therefore **no runtime component at all**. Nineteen files went: those three
kinds' assets, ConfigMaps, RestDefinitions and samples, `deployment-plugin.yaml`,
`service-plugin.yaml`, `_helpers.tpl` (it held only the two plugin helpers), the whole
`plugin/` Go tree, and `.github/workflows/release-image.yaml`. The three
`<Kind>Configuration` entries left `chart/samples/configurations.yaml`, which now carries
28. Nothing is `tpl`-rendered any more either: the per-operation `servers` overrides that
forced it were the plugin's routing, so all 28 ConfigMaps are a plain `.Files.Get`.

**Why: the caller is gone.** Those three were the transport of the legacy
blueprint-publish path — the Autopilot builder writing a chart tree to a repo as
`github.krateo.io` CRs (`GitRef` → `RepoContent` per file → `PullRequest`). The frontend
now defaults to an SCM-agnostic route: `AUTOPILOT_PUBLISH_VIA_GIT_PROVIDER` defaults to
`"true"` in the frontend chart's `values.yaml` **and** its `values.schema.json`, so a
fresh install publishes through a `BuilderPublish` claim over `git-provider`, and the
`github.krateo.io` route is the explicit `"false"` fallback. They were also the only kinds
still routed through the plugin, so removing them and the plugin was one change rather than
two. This retires a superseded path; no current capability moved or was lost with it.

**The knowledge survives the deletion.** One design document per removed kind records what
the kind did, what the plugin's handlers did for it and why, and exactly what it would take
to bring the kind back **natively**: [design-gitref](./design-gitref.md),
[design-repocontent](./design-repocontent.md),
[design-pullrequest](./design-pullrequest.md). Their headline findings:

- **`PullRequest` comes back whole today.** Its only plugin behaviour was flattening
  `head`/`base` on observe; one whole-document `responseTransform` on the get verb (plus
  `compareScope: updatable`) replaces it, and fixes the fork case the plugin got wrong.
- **`RepoContent` comes back fully native today.** `status.sha` auto-populates the update
  body, `responseTransform`s replace the content normalisation, and the `%252F`
  double-escape that shaped the old handler is fixed upstream in 0.23.0 (#113). The one
  loss is a bounded 422-retry the next resync recovers.
- **`GitRef` comes back except for one thing.** Resolving the base HEAD sha on create is a
  pre-call dependent read `RestDefinition` cannot express — tracked as oasgen-provider
  **#120**. Natively, the kind returns with `spec.sha` as a required input; observe, update
  and delete are native with no caveat.

Release is simpler by exactly one artifact: the tag now drives `release-oci.yaml` alone,
publishing the chart, with no image to co-version ([release](./release.md)).

Verified: `helm lint` clean; `helm template` renders 28 ConfigMaps + 28 RestDefinitions
with zero plugin references anywhere in the output; every RestDefinition path and method
cross-checked against its own OAS document; and all 28 rendered RestDefinitions accepted by
the **deployed** `restdefinitions.ogen.krateo.io` CRD at oasgen-provider 0.23.0 on
our integration cluster via `kubectl apply --dry-run=server`. As before, there is **no** live end-to-end
run against GitHub for any kind.

## 2026-09-09 — four kinds become 31

The chart now ships 31 `RestDefinition`s. The 27 new ones are **native** — none of them
touches the companion plugin, which still serves only `GitRef`, `RepoContent` and
`PullRequest`. Coverage is now access (`Team`, `TeamRepo`, `TeamMembership`,
`Collaborator`, `OrgMembership`), repository configuration (`RepoWebhook`, `OrgWebhook`,
`DeployKey`, `Environment`, `RepoRuleset`, `OrgRuleset`, `Autolink`, `BranchProtection`),
CI/CD (`ActionsVariableRepo`, `ActionsVariableOrg`, `EnvironmentVariable`, `RunnerGroup`,
`DeploymentBranchPolicy`, `Workflow`), work tracking (`Label`, `Milestone`, `Issue`,
`Release`, `Deployment`) and governance (`CustomProperty`, `CodeSecurityConfig`,
`AutomatedSecurityFixes`), on top of the four git-transport kinds. Each new kind is a
`RestDefinition` + a trimmed OpenAPI spec + the ConfigMap wrapping it, and a
`<Kind>Configuration` in `chart/samples/configurations.yaml`, which now carries all 31.
One PAT still drives the whole chart — the Configurations may all share one name — but
what that PAT must be *allowed* to do now varies by kind: the git-write kinds need only
contents/refs/pulls, `Repository` needs org repository creation, and the org-scoped kinds
(`Team`, `OrgMembership`, the rulesets, the runner group) need org admin rights.

**What is deliberately absent.** GitHub Actions, Dependabot and Codespaces *secrets* are
not expressible as a `RestDefinition` and were not attempted: writing one requires an
`encrypted_value` — a LibSodium sealed box — plus the `key_id` of a repository public key
that has to be fetched first, which is client-side crypto and a dependent lookup, neither
of which a RestDefinition can do. Variables are **not** secrets (GitHub stores and returns
`value` verbatim), which is why all three variable kinds are here and no secret kind is.
`VulnerabilityAlerts` was evaluated and dropped for an unrelated reason: `GET
/repos/{owner}/{repo}/vulnerability-alerts` answers 404 when the feature is off and **204
with no body** when it is on, so it never returns a body at all — nothing to derive a
status schema from, nothing for a drift predicate to read. `AutomatedSecurityFixes` is the
contrast that makes the rule concrete: its GET *does* return a body (`enabled`, `paused`),
so it is expressible, and it is covered.

**`compareScope`, split four ways.** 23 kinds declare `updatable` — compare exactly what
the update body can express, which needs both oasgen ≥ 0.23.0 and an update verb. Five
leave the default `fullSpec` (`GitRef`, `RepoContent`, `PullRequest`, `Workflow`,
`AutomatedSecurityFixes`); for the last two that is a checked conclusion rather than an
omission — their specs hold nothing but path parameters, so `fullSpec` compares nothing
and cannot report false drift, and the drift that matters is caught by a `notFoundBody`
predicate instead. `Autolink` sets `fullSpec` explicitly: it has no update verb, but its
GET echoes the whole resource, so an edited CR *should* report drift, because the fix is
delete-and-recreate and `identifiersAndStatus` would report Ready while the spec and the
repository disagreed. `DeployKey` and `Deployment` use `identifiersAndStatus` — both also
have no update verb, so `updatable` is unavailable to them, and for both the compared set
under `fullSpec` would be a field nothing could ever fix. With 23 kinds on `updatable`,
the chart's effective floor is now oasgen-provider **0.23.0**, not the 0.20.0 recorded
below.

**Four defects the verification pass caught**, each fixed in the file it belongs to:

- **`Team`'s update answers 201, not 200.** GitHub returns 201 when the PATCH actually
  changes something and 200 only "when the updated information already exists" — and the
  controller issues an update *only* after observing drift, i.e. exactly in the 201 case.
  rest-dynamic-controller accepts only the 2xx codes the operation declares, so a document
  listing 200 alone would have turned every real team rename into `invalid status code:
  201`, forever. Both codes are declared.
- **`Deployment`'s `auto_merge` defaults to true at GitHub.** When `ref` is behind the
  default branch, that default makes GitHub merge instead of deploying and answer 202 with
  a message body: no deployment, no id, nothing for status to hold, and a get verb that
  sources `{deployment_id}` from `status.id` can then never address anything — a green
  create with a permanently unobservable CR. The asset pins the default to `false`, the
  same call `repository.yaml` makes on `auto_init`.
- **`Milestone`'s `due_on` can be written but never compared.** GitHub treats a due date
  as a day: it discards the time and stores midnight *in the timezone of the account that
  owns the token*, then echoes it back in UTC. Measured over ~120 dated milestones on
  public repositories, only about half come back at midnight UTC, and within a single
  repository the offset flips exactly at the US daylight-saving boundaries — a server
  converting a date in a fixed timezone, not a client echo. For a positive UTC offset even
  the date differs (an Europe/Rome token writing `2026-12-31` reads back
  `2026-12-30T23:00:00Z`). Left in the update body it would have been a compared field and
  therefore a PATCH on every reconcile forever, one that "succeeds" each time. It is
  create-only; what GitHub stored is readable on `status.due_on`.
- **`Collaborator` over-reports the role.** The obvious observe endpoints are both wrong:
  `GET /collaborators/{username}` returns 204/404 with no body, and
  `.../permission` returns the *effective* permission, so any org member on an org repo
  reads back as an existing, up-to-date collaborator and the PUT never fires. Observe is a
  `findby` over the collaborator list pinned to `affiliation=direct`, the one view that
  reports the repository-level grant this CR owns, and a `fieldMapping` aliases GitHub's
  display vocabulary (`read`/`write`) onto the request's (`pull`/`push`). What remains is
  documented rather than papered over: when a user's effective role *exceeds* the grant
  (an org owner, or a team granting more), observe reports the higher role and the pair
  loops one findby + one PUT per reconcile — GitHub exposes no way to read the
  repository-level grant on its own.

Verified: `helm lint` clean; all 31 kinds render; every RestDefinition path and method
cross-checked against its own OAS document, with zero mismatches; and all 31 rendered
RestDefinitions accepted by the **deployed** `restdefinitions.ogen.krateo.io` CRD at
0.23.0 via `kubectl apply --dry-run=server` under throwaway names, with absence confirmed
afterwards. There is **no** live end-to-end run against GitHub for any kind — the
behaviours recorded above come from the API's own documents and from read-only
measurement, not from a round trip through a controller.

## 2026-09-10 — `Repository` has no delete verb, so a cascade cannot destroy repositories

Removing the CR now ORPHANS the GitHub repository instead of deleting it. `Repository` has
`create`, `get` and `update`, and no `delete`.

This is a safety change, not a tidy-up. oasgen-provider deletes a RestDefinition's CRD
**unconditionally** (`SkipCRD: false`), which cascade-deletes every CR of that kind, which runs
every finalizer. With a delete verb, that chain ended in `DELETE /repos/{org}/{name}`. So deleting
the RestDefinition, uninstalling the chart, or any CRD-version migration would have **destroyed
every repository this kind ever created, and the code in them.** That is oasgen-provider **#125**,
found on our integration cluster where a duplicate `github-provider-kog` install could not be hand-cleaned for
exactly this reason — the safe move was to leave the duplicate running.

Verified before making the change, because the obvious risk was reintroducing a finalizer wedge
like the one that killed GitRef: rest-dynamic-controller handles an absent delete verb by logging
"API action delete not found" and **returning nil** (`restResources.go` `Delete`, `apiCall == nil`
branch at 0.23.0). The finalizer is released, the CR goes, the external resource is left alone.
Nothing wedges.

The trade is deliberate and asymmetric. A leaked repository is an inconvenience someone can delete
in GitHub. A destroyed one is not recoverable from here, and for a blueprint DESTINATION repo
"removing the CR should never remove the code" is plainly the right default. Restore the verb only
once the #125 guard exists upstream, and then only behind a per-CR opt-in.

Docs corrected everywhere they claimed the opposite — `api.md`, `overview.md`, `usage.md` and
`examples.md` all said deleting the CR deletes the repository, which was true when written.

## 2026-09-10 — `Repository` no longer reconciles a rename

`name` is out of the PATCH body, so it leaves the `updatable` compare set. Renaming a repository is
no longer something drift reconciliation can decide to do.

Found in production on our integration cluster, the first day this chart ran real traffic. `builder-publish`
1.8.0 created six `Repository` CRs from live BuilderPublish claims; two failed, and one of them was
this:

`publish-tk-petstore-repo` targets `krateo-platformops/krateo-oas`, which **has been renamed to
`krateo-platformops/oas`**. GitHub redirects a renamed repo, so the observe GET follows it and
reports `name: oas` while the spec still says `krateo-oas`. With `name` compared, that read as
drift and the controller issued a PATCH — which GitHub answered **307**, surfacing as
`update failed: unexpected status: 307`.

The error was the good outcome. Had that redirect been followed, the reconcile would have RENAMED a
live repository back to a stale name nobody asked for. A kind that quietly renames real
repositories to satisfy its own drift check is worse than one that errors.

`name` remains a path parameter and a create-body field, so creating and addressing a repository are
unchanged. Only rename-reconciliation is gone.

**The other failure is NOT fixed here and is not a bug in this chart.** `publish-cnpg-cluster-repo`
targets `EdmondDantes21/cnpg-cluster` — and `EdmondDantes21` is a **User**, not an Organization. This
kind models only `POST /orgs/{org}/repos`; GitHub's user-owned create is `POST /user/repos`, and a
RestDefinition has one create verb and cannot choose between two paths (recorded when the kind was
written). The observed 404 on PATCH is GitHub declining to confirm a repository the token cannot
write. The fix belongs upstream of here: either the publish destination should be org-owned, or
per-verb path selection has to exist. See oasgen-provider #120 for the shape of that gap.

## 2026-09-09 — oasgen-provider 0.23.0: `Repository` moves to `compareScope: updatable`

Our integration cluster was upgraded to oasgen-provider **0.23.0**, which adds a third `compareScope`
value. `Repository` now uses it, replacing the `identifiersAndStatus` recorded below.

`updatable` compares exactly the fields the UPDATE verb's request body can express, derived
from the OAS. That is the set this kind wanted all along: the three create-only fields
(`auto_init`, `gitignore_template`, `license_template`) drop out — a field the update cannot
send is one the controller cannot fix, so comparing it can only produce an update that
changes nothing — while `description`, `homepage`, `private`, `visibility`, `has_issues`,
`has_wiki`, `has_projects`, `default_branch` and `archived` stay compared and stay fixable.
It requires an update verb, which `Repository` has.

So the documented cost of the earlier setting — that editing `description` or `private` on
an applied CR was silently never pushed — is gone. This strictly replaces it; there is no
reason to prefer `identifiersAndStatus` here.

Verified against the live cluster rather than inferred: all four RestDefinitions, plus the
`GitRef` short-ref fix on its branch, were accepted by the deployed
`restdefinitions.ogen.krateo.io` CRD at 0.23.0 via `kubectl apply --dry-run=server` under
throwaway names — including the CRD's own "requires an update verb" validation on
`updatable`. Nothing was created.

0.23.0 also carries four fixes this chart cares about: the `%252F` double-escape in query
values (#113), a delete-finalizer arbiter (#103), 200-tombstone-is-absence (#111), and
nested dotted identifier selectors (#106). The chart still requires **≥ 0.20.0** in general;
`compareScope: updatable` specifically requires **≥ 0.23.0**.

> **Corrected the same day** — the reason given above is wrong, and the wrong reasoning was
> copied into other kinds and into the docs before it was caught. The three create-only
> fields were never compared under `fullSpec` either: the drift comparison **skips** any
> spec key the observe response does not carry — `rmValue, ok := rm[key]; if !ok
> { continue }` in rest-dynamic-controller `internal/tools/comparison`, reached from
> `isCRUpdated` (`internal/controllers/helpers.go`), which projects the spec onto
> `scopeFields` only for `identifiersAndStatus` and `updatable`. An absent key therefore
> contributes nothing under *every* scope, and the same goes for path parameters. What
> genuinely loops is a key the response **does** carry, in a different shape or a
> server-normalised value the update cannot fix — `TeamRepo`'s string `owner` against an
> owner object, `PullRequest`'s `head`/`base`, `Milestone`'s re-timed `due_on`,
> `Collaborator`'s effective `role_name`, `Issue`'s `labels`/`assignees` — which is why
> *those* kinds genuinely need `updatable`. For `Repository` it is defensive rather than
> load-bearing: it and `fullSpec` should agree today, and it is kept because it states the
> intent explicitly and stays correct if a field the `PATCH` cannot send is ever added.
> **No `compareScope` value changed** as a result — only the reasoning was wrong.

## 2026-09-09 — renamed to `github-provider-kog`, chart included

The repository and the Helm chart are both now `github-provider-kog`; they were
`krateo-github-provider-kog`. The chart name is what consumers pin, so it was renamed while
**nothing pins it yet** — the installer's `component-pins.yaml` has no entry for it — rather than
after, when a rename would mean re-pinning and a stale package.

The name was not free until now: a forked alternative (`github-provider-kog-chart`, a copy of an
older upstream chart) already published `charts/github-provider-kog`.
That fork has been deleted along with its package, and this — the from-scratch provider — takes
the name.

Consequences worth knowing:

- New releases publish to `oci://ghcr.io/krateo-blueprints/charts/github-provider-kog`. The old
  `charts/krateo-github-provider-kog` package (one version, `0.1.11`) is now stale. Nothing
  references it; it can be deleted whenever someone wants to.
- **The plugin image deliberately keeps its old name**, `krateo-github-provider-kog-plugin`. The
  plugin is on its way out — every kind it serves is being moved to native RestDefinition features
  — so renaming it would publish a second package only to delete it again, and orphan the versions
  already pushed. When the plugin goes, its Deployment, Service and image go together.
- Rendered values are unchanged except the `app.kubernetes.io/part-of` label. The `pluginName`
  helper builds its name from `.Release.Name`, not the chart name, so
  `spec.selector.matchLabels` — which Kubernetes treats as immutable on a Deployment — is
  byte-identical. The rename is safe to roll onto an existing install.
- The Go module path moved with the repo
  (`github.com/krateo-blueprints/github-provider-kog/plugin`). Nothing imports it; the plugin is a
  single `main` package.

## 2026-09-09 — `Repository`: create the destination repo, not just write into it

A fourth kind, `Repository`, maps GitHub's repository API onto `github.krateo.io`: create
on `POST /orgs/{org}/repos`, get/update/delete on `/repos/{org}/{name}`. All four verbs
are **native** — `Repository` never touches the companion plugin, so its ConfigMap is
copied verbatim rather than `tpl`-rendered (the other three are `tpl`-rendered only
because they carry per-operation `servers` overrides pointing at the plugin).

It is ordered first in the authoring chain — `Repository` → `GitRef` → `RepoContent` (per
file) → `PullRequest`. Until now a blueprint could only be published into a repository
someone had already created by hand. `auto_init` defaults to `true` in the OAS, and that
default is load-bearing: a repository created without it has no commit and therefore no
default branch, so a `GitRef` has no base sha to branch from and a `RepoContent` has
nothing to commit against.

**`compareScope: identifiersAndStatus`, and what it costs.** Three fields in the create
body — `auto_init`, `gitignore_template`, `license_template` — are create-only: GitHub
accepts them on `POST` and never echoes them back on `GET`. Under the default `fullSpec`,
Observe compares every spec field against the GET response, so those three would read as
permanent drift and the controller would `PATCH` the repository on every single reconcile,
forever, against an API with a 5000 req/hr budget. `identifiersAndStatus` compares only
`name` plus the `additionalStatusFields`, which ends the loop — and its cost is real and
accepted: editing `description` or `private` on an existing CR is **not** pushed to
GitHub. For a create-once destination repository that trade is right. At the version
available when this was written the enum had only these two values, so the alternative
was not a narrower compare but dropping the three create-only fields from the create body
— which means losing `auto_init`, the thing that guarantees a default branch.

> **Superseded the same day** — see *oasgen-provider 0.23.0* below. `updatable` compares
> exactly what `PATCH` can send, which ends the loop *and* keeps mutable fields
> reconciled, so the cost recorded above no longer applies.

> **Corrected the same day** — there was no loop to end. The "permanent drift, `PATCH` on
> every single reconcile forever" reasoning above is wrong: the comparison skips a spec key
> the GET response does not carry, so the three create-only fields could not have drifted
> under `fullSpec` at all. Full correction, with the controller code, under *oasgen-provider
> 0.23.0*. The setting recorded here was already superseded, and no `compareScope` value
> changed because of the correction.

Two smaller decisions. The path parameters are named `org` and `name`, not GitHub's
`owner`/`repo`: the same two CR fields then serve the create path (`/orgs/{org}/repos`),
the create body (`name`) and the get/update/delete path (`/repos/{org}/{name}`), so the
generated CRD carries one pair of fields instead of an `org`/`owner` duplicate the author
has to keep in sync. And `POST /user/repos` is deliberately not modelled: a
`RestDefinition` has one create verb and cannot choose between two paths, and Krateo
destinations are org-owned.

`Repository` also asks more of the PAT than the other three — repository creation in the
org (classic token `repo`; fine-grained token org **Administration: read & write**) on top
of the contents/refs/pulls scopes. Its own `RepositoryConfiguration` joins the set in
`chart/samples/configurations.yaml`; all four may share a name.

Verified so far: `helm lint` clean; `helm template` renders 4 ConfigMaps + 4
RestDefinitions; every RD path and method cross-checked against its own OAS document; the
identifiers and `additionalStatusFields` confirmed present in the `Repository` response
schema; and the rendered RestDefinition accepted by the deployed
`restdefinitions.ogen.krateo.io` CRD on our integration cluster via `kubectl apply --dry-run=server`
under a throwaway name (nothing created, absence verified afterwards). There is **no**
live end-to-end run of `Repository` against GitHub yet.

Unrelated to the kind, and recorded here because this is the change set it landed in: the
GitHub repo is now `krateo-blueprints/github-provider-kog`. The Helm chart is still named
`github-provider-kog` and still publishes to `charts/github-provider-kog`;
that rename is deferred because the shorter name is currently held by another published
package.

## 2026-08-11 — Documentation Standard adoption

The repo adopts the Krateo Documentation Standard (OKF): the invariant docs bundle
(`index`/`overview`/`usage`/`configuration`/`api`/`examples`/`release`/`log` +
`llms.txt`), a runnable `examples/blueprint-authoring`, a rewritten six-section
`README.md`, and the shared `lint-docs` check wired into a new `lint.yaml`. Part of
krateo-platformops/installer#52.

## Design decisions worth keeping

- **KOG, not a forked provider.** Every kind is a pure OpenAPI mapping
  (`RestDefinition` + trimmed spec); oasgen-provider (≥ 0.23.0, for `compareScope:
  updatable`) generates the CRDs and auto-deploys a `rest-dynamic-controller` per kind.
  The chart ships no controller of its own — and since the plugin's removal, no runtime
  component of any kind.
- **No proxy.** All 28 kinds are native: every verb goes straight to GitHub. The
  companion plugin existed for exactly three kinds and was deleted with them. When a kind
  needs more than a plain OpenAPI mapping, the answer is a 0.23.0 RestDefinition feature —
  `responseTransform`, `fieldMapping`, `compareScope` — not a service; where even that is
  not enough, the gap is written down (`docs/design-*.md`) instead of coded around.
- **The chart carries no credential.** The token lives in an out-of-band Secret
  referenced by the oasgen-generated `<Kind>Configuration` CRs, which whatever drives the
  kinds only references.
- **One tag, one artifact.** A bare-semver tag drives `release-oci.yaml`, which packages
  the chart. There is nothing else to publish and nothing to co-version.

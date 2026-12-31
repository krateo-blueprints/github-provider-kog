---
type: Runbook
title: github-provider-kog — validating an oasgen-provider release
description: How to run the oasgen-validate workflow against any oasgen-provider release — ten kind-cluster layers (f901, unans1019, rcverbs, ifv, pagelink, crp, topics, cpv, orginfo, orgpropertyinfo) that drive this chart's RestDefinitions against a fake GitHub — what each layer covers, and how to read its RESULT line.
resource: oci://ghcr.io/krateo-blueprints/charts/github-provider-kog
tags: [oasgen-provider, ci, validation, kind, runbook]
timestamp: 2026-12-08T00:00:00Z
---

# Validating an oasgen-provider release

This chart is only RestDefinitions; every behaviour a user sees comes from the oasgen-provider that turns them into
controllers. `lint.yaml` checks the chart against the oasgen it declares (`hack/floor-admit.sh`, `hack/floor-runtime.sh`).
The `oasgen-validate` workflow answers the other question: **does a given oasgen-provider release still behave the way this
chart needs?** Run it for every new release.

```sh
gh workflow run oasgen-validate.yaml -f oasgen_version=X.Y.Z      # X.Y.Z or X.Y.Z-rc.N, no leading v
gh run list --workflow oasgen-validate.yaml
```

It also runs on a pull request that touches `hack/oasgen-validate/**`, `chart/Chart.yaml` or the workflow file. With no version
given, the workflow reads the floor from the chart itself (the lowest `>=` bound of the `krateo.io/requires-oasgen-provider`
annotation in `chart/Chart.yaml`) and runs the layers at that release, so the pull-request run cannot drift from what the chart
declares: the chart does not install below its floor, and a harness change is checked against the oldest release the chart
supports. (It used to be a fixed 1.11.0, which stopped being a valid target once the floor moved to 1.14.0.) A dispatch run uses
the version you pass.

## What runs

One job per layer, each on its own kind cluster (Kubernetes 1.36), in parallel (`pagelink` installs all 34 kinds, so it starts 34 controller pods). Each installs `oasgen-provider-crds` and
`oasgen-provider` at the requested version from `oci://ghcr.io/krateo-platformops/charts`, then this chart **from the
checkout** (a subset of kinds, `githubBaseUrl` pointing at a fake GitHub served from the cluster as
`http://fake.krateo-system.svc.cluster.local:8080`). No real GitHub and no credential are involved: the token Secret holds the
literal `dummy-not-a-credential`. On GitHub-hosted runners the layers took 16 to 36 minutes at oasgen-provider 1.11.0, mostly fixed observation windows (resync is
3 minutes, escalation bound 15 minutes); the job timeout is 90 minutes (130 for `crp`, which waits out a real one-hour clock).

| Layer | What it covers |
|-------|----------------|
| `f901` | A create that gets no HTTP status (oasgen-provider [#901](https://github.com/krateo-platformops/oasgen-provider/issues/901)) on a findby kind (`PullRequest`): `CreateOutcomeUnknown`, escalation to `CreateOutcomeUnresolved` with one log line and one Warning event, adoption when the vendor did store the object, and a delete released with `DeleteNotDeclared`. |
| `unans1019` | A kind whose existence check can never answer (`Issue`, `Milestone`) reports `CreateOutcomeUnanswerable` and releases its delete without escalating, even when the controller cannot read the credential Secret ([#1019](https://github.com/krateo-platformops/oasgen-provider/issues/1019)); `Label` is the answerable control that does escalate. |
| `rcverbs` | Verbs a kind does not declare and the drift latch: `Autolink` (no update) and `DeployKey` (no update, `identifiersAndStatus`), `Issue` (no delete), `Label` (update, converging and non-converging fakes), `RepoContent` and `Workflow` edits, and a `RepoContent` edited while its controller is down (the applied-spec digest). |
| `ifv` | `Issue.issue_field_values`, a create-time-only field with a `oneOf` value: the generated CRD schema, JSON types preserved in the create body, `SpecChangeOutsideCompareScope` held across resyncs, and no repeated PATCH whatever shape the vendor returns. |
| `pagelink` | A `pageNumber` findby ended by GitHub's `Link` header (oasgen-provider [#1242](https://github.com/krateo-platformops/oasgen-provider/issues/1242), 1.14.0), on `PullRequest` (the same declaration is on `Collaborator` and `UserRepository`). The fake sends the header the way GitHub does: none when a result fits on one page, `rel="next"`+`rel="last"` on page 1 of a longer one and only `rel="prev"`+`rel="first"` on its last page. Cases: (A) 3 PRs, no `Link`, an existing head/base is adopted with no POST; (A0) the same single page with the target absent: the end signal is consulted, `absentMeans: lastPage` ends the walk, exactly one POST; (B) 105 PRs, a PR on page 2 is adopted with no POST and page 2 was requested; (C) a head/base on neither page: both pages requested, then exactly one POST; (D) for all 34 RestDefinitions `status.schemaWarnings` (a list of strings, `[Code] ...` with an optional `generation error` or `validation error` prefix) has no entry whose leading code is `PageNumberWithoutEndSignal`, the 3 RDs read back `absentMeans: lastPage`, and a no-`response` copy of the RD does draw that code (positive control). Each case counts listing GETs (at least 1), so a zero-POST result cannot come from a stalled loop. A control phase then patches the RD to `absentMeans: indeterminate`, waits for the patched value to read back (the controller reads the RD live and does not restart) and runs fresh CRs: (A-ctl) a single page with the target present is still adopted, because the walk stops at a match and never consults the end signal; (A0') a single page with the target absent is not created (no POST over a window longer than one resync), Ready is not True and a Warning event is raised; (B') and (C') give the same verdicts as B and C, because `absentMeans` only decides when the header is absent. `lastPage` is restored and read back at the end. |
| `crp` | oasgen-provider's Ready reason `CreateRefusedPersistently` against its real clock, the annotation `krateo.io/create-refused-since` (write-once, stamped at the first refused create; the hour is measured from it, not from Ready's `lastTransitionTime`). A fake vendor answers every create of a `DeployKey` 422 and the layer samples the CR every 10 s for about an hour: (E1) the stamp appears within one reconcile of the first refused POST in the fake's own log; (E2) it never changes and is never cleared; (E3) the reason is not reported before stamp + 3600 s and is reported within 900 s after it; (E4) a `PullRequest` refused the same way (a `DeployKey` has no findby, so only a findby kind makes an observe error possible) has its listing answered 500 for 300 s, starting 1200 s after its stamp: the fake must serve the 500s and Ready must go Unknown (otherwise the run is an instrument failure), the stamp must hold, and the report must still arrive at stamp + 3600 s, not an hour after the Unknown; (E5) after the report the fake accepts the create: Ready=True within 900 s and `metadata.generation` constant, with `external-create-succeeded` and the stamp recorded as information; (C1) a `DeployKey` whose creates are accepted from the start never gets the stamp or the reason. 11 expectations. Takes about 70 minutes on a GitHub runner (67 measured); the timeout leaves room. |
| `topics` | `RepoTopics`, the whole topic set of one repository, against a fake GitHub that returns the names **reverse-sorted** whatever order it was sent, lowercases and de-duplicates like GitHub, and answers 200 `{"names":[]}` for a repository with no topics. Proves the set comparison (`uniqueItems` on scalar items, `SetTypedArrayPaths`): one `PUT` at create, none over a 660 s window although the order differs (with the control that it does), a restore after an out-of-band removal and after an out-of-band clear, an edit sent as one `PUT`, and delete as one `PUT` with `names: []` and no `DELETE`. Also the generated CRD (list type `set`, `minItems`, `maxItems`, `pattern`) and admission (uppercase, underscore, 21 items, 51 characters, duplicate and empty list refused; four boundary controls admitted). 34 expectations. |
| `cpv` | `RepoCustomPropertyValue`, one custom property of one repository: **is a value changed on GitHub put back?** A fake GitHub that behaves as measured (the listing is an unpaged array holding only the properties that are set, `multi_select` values returned **sorted**, `PATCH` merges and `value: null` unsets, an undefined name is 422 `Unexpected property`) with a test-only admin endpoint, outside `/repos` and marked `admin` in the log, that changes or unsets a value out of band without being counted as the controller's `PATCH`. Cases: create sends one `PATCH` for a string property and one for a `multi_select` whose `values` are sent unsorted (with the control that the fake returns them in a different order, so the order differs while the set is equal); a 660 s hold with 0 `PATCH`es; an out-of-band change restored by exactly one `PATCH`, then an out-of-band unset restored by exactly one `PATCH`, then a hold with none; a spec edit sent as one `PATCH`; an out-of-band edit of a different property that no CR owns causes 0 `PATCH`es; delete is one `PATCH` with `value: null` for that property only and leaves the other values on the fake alone. Counts are printed, not only PASS/FAIL. The definitions come from `CustomProperty` CRs (not seeded in the fake): one `PUT` each, one `PUT` for an `allowed_values` edit, none over the hold; a value outside `allowed_values` gets GitHub's exact 422 text and the CR is not Ready; deleting a `CustomProperty` is one `DELETE` and drops its value from every repository. 45 expectations. Takes about 65 minutes. |
| `orginfo` | `OrgInfo`, the read-only lookup of an organization's numeric id, against a fake GitHub: the id arrives; an unknown organization is not Ready (`CreateNotDeclared`); a changed id behind the same name is followed; a 500 neither erases nor changes the id; deleting sends no request. No request other than `GET` is sent in the whole run. |
| `orgpropertyinfo` | `OrgPropertyInfo`, against a fake GitHub that answers with a bare list. Runs on 1.25.0 even where the other layers run on the chart's floor, and first shows that the 1.24.0 CRDs refuse its `RestDefinition`. Count and names arrive, in the vendor's order; an empty list is count 0 and `names: []`; a 500, both kinds of 403, a 404 and an unfinished page walk keep the last values and are not `Ready=True`; no request other than `GET` is sent. Last, a list in two pages whose rows hold whole numbers, which is not what GitHub sends: from 1.26.0 the names of both pages arrive; below it the controller stops with `cannot deep copy int`, and the layer expects that. |

**Reusing the fake.** `hack/oasgen-validate/cpv/fake.py` models both custom-property kinds (organization definitions, per-repository values with GitHub's 422 texts, and repositories that exist only when seeded). Its header documents every route, the admin routes, the log format, and which behaviour is measured and which is an approximation. Run it standalone with `PORT=8080 python3 hack/oasgen-validate/cpv/fake.py`, seed a repository with `GET /_admin/repo/<repo>`, and point the chart's `githubBaseUrl` at it.

The harnesses live in `hack/oasgen-validate/<layer>/` (`run.sh` plus its fake GitHub and analyzer, standard library Python
only). Each header lists every expectation. A harness refuses any kube context that is not `kind-*`, and refuses a cluster that
already has an oasgen-provider.

## Reading the result

Each job prints `EXPECT <what>: PASS|FAIL` lines and ends with one line:

```
RESULT: 67/67 expectations pass
```

The job is green only when every expectation passed (and, for `f901`, the `#967` assertion held and no instrument failed).
The expectation counts at oasgen-provider 1.11.0 are 10 (`f901`), 28 (`unans1019`), 67 (`rcverbs`) and 16 (`ifv`), `pagelink` has 36 and `crp` has 11 (both need 1.14.0 or later, so they have no 1.11.0 count); a different
count on another version is normal when the version selects a different column of expectations, but a drop on a version of
the same family is worth a look. The step summary repeats the RESULT line.

Every job uploads its output directory as the artifact `oasgen-validate-<layer>-<version>` (snapshots, controller logs, fake
request logs, events and `summary.txt`), also when it fails. A FAIL line names the expectation; the artifact holds the evidence.
A line `INSTRUMENT FAILED` means a capture was empty and the result is not interpretable; it is never read as a pass.

Two lines are information, not failures: `ifv`'s `F2c-null: dry-run rc=1 -> REFUSED` records that the apiserver rejects a null
value, and the `F2a`/`F2b` lines record what it admits.

A failing expectation on a new release is a finding about that release. Before changing a harness, check the release notes of
the oasgen-provider version for an intended behaviour change, and report the difference upstream rather than relaxing the check.

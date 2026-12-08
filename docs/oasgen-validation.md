---
type: Runbook
title: github-provider-kog — validating an oasgen-provider release
description: How to run the oasgen-validate workflow against any oasgen-provider release — five kind-cluster layers (f901, unans1019, rcverbs, ifv, pagelink) that drive this chart's RestDefinitions against a fake GitHub — what each layer covers, and how to read its RESULT line.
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

One job per layer, each on its own kind cluster (Kubernetes 1.36), in parallel (`pagelink` installs all 33 kinds, so it starts 33 controller pods). Each installs `oasgen-provider-crds` and
`oasgen-provider` at the requested version from `oci://ghcr.io/krateo-platformops/charts`, then this chart **from the
checkout** (a subset of kinds, `githubBaseUrl` pointing at a fake GitHub served from the cluster as
`http://fake.krateo-system.svc.cluster.local:8080`). No real GitHub and no credential are involved: the token Secret holds the
literal `dummy-not-a-credential`. On GitHub-hosted runners the layers took 16 to 36 minutes at oasgen-provider 1.11.0, mostly fixed observation windows (resync is
3 minutes, escalation bound 15 minutes); the job timeout is 90 minutes.

| Layer | What it covers |
|-------|----------------|
| `f901` | A create that gets no HTTP status (oasgen-provider [#901](https://github.com/krateo-platformops/oasgen-provider/issues/901)) on a findby kind (`PullRequest`): `CreateOutcomeUnknown`, escalation to `CreateOutcomeUnresolved` with one log line and one Warning event, adoption when the vendor did store the object, and a delete released with `DeleteNotDeclared`. |
| `unans1019` | A kind whose existence check can never answer (`Issue`, `Milestone`) reports `CreateOutcomeUnanswerable` and releases its delete without escalating, even when the controller cannot read the credential Secret ([#1019](https://github.com/krateo-platformops/oasgen-provider/issues/1019)); `Label` is the answerable control that does escalate. |
| `rcverbs` | Verbs a kind does not declare and the drift latch: `Autolink` (no update) and `DeployKey` (no update, `identifiersAndStatus`), `Issue` (no delete), `Label` (update, converging and non-converging fakes), `RepoContent` and `Workflow` edits, and a `RepoContent` edited while its controller is down (the applied-spec digest). |
| `ifv` | `Issue.issue_field_values`, a create-time-only field with a `oneOf` value: the generated CRD schema, JSON types preserved in the create body, `SpecChangeOutsideCompareScope` held across resyncs, and no repeated PATCH whatever shape the vendor returns. |
| `pagelink` | A `pageNumber` findby ended by GitHub's `Link` header (oasgen-provider [#1242](https://github.com/krateo-platformops/oasgen-provider/issues/1242), 1.14.0), on `PullRequest` (the same declaration is on `Collaborator` and `UserRepository`). The fake sends the header the way GitHub does: none when a result fits on one page, `rel="next"`+`rel="last"` on page 1 of a longer one and only `rel="prev"`+`rel="first"` on its last page. Cases: (A) 3 PRs, no `Link`, an existing head/base is adopted with no POST; (A0) the same single page with the target absent: the end signal is consulted, `absentMeans: lastPage` ends the walk, exactly one POST; (B) 105 PRs, a PR on page 2 is adopted with no POST and page 2 was requested; (C) a head/base on neither page: both pages requested, then exactly one POST; (D) for all 33 RestDefinitions `status.schemaWarnings` (a list of strings, `[Code] ...` with an optional `generation error` or `validation error` prefix) has no entry whose leading code is `PageNumberWithoutEndSignal`, the 3 RDs read back `absentMeans: lastPage`, and a no-`response` copy of the RD does draw that code (positive control). Each case counts listing GETs (at least 1), so a zero-POST result cannot come from a stalled loop. A control phase then patches the RD to `absentMeans: indeterminate`, waits for the patched value to read back (the controller reads the RD live and does not restart) and runs fresh CRs: (A-ctl) a single page with the target present is still adopted, because the walk stops at a match and never consults the end signal; (A0') a single page with the target absent is not created (no POST over a window longer than one resync), Ready is not True and a Warning event is raised; (B') and (C') give the same verdicts as B and C, because `absentMeans` only decides when the header is absent. `lastPage` is restored and read back at the end. |

The harnesses live in `hack/oasgen-validate/<layer>/` (`run.sh` plus its fake GitHub and analyzer, standard library Python
only). Each header lists every expectation. A harness refuses any kube context that is not `kind-*`, and refuses a cluster that
already has an oasgen-provider.

## Reading the result

Each job prints `EXPECT <what>: PASS|FAIL` lines and ends with one line:

```
RESULT: 67/67 expectations pass
```

The job is green only when every expectation passed (and, for `f901`, the `#967` assertion held and no instrument failed).
The expectation counts at oasgen-provider 1.11.0 are 10 (`f901`), 28 (`unans1019`), 67 (`rcverbs`) and 16 (`ifv`), and `pagelink` has 36 (it needs 1.14.0 or later, so it has no 1.11.0 count); a different
count on another version is normal when the version selects a different column of expectations, but a drop on a version of
the same family is worth a look. The step summary repeats the RESULT line.

Every job uploads its output directory as the artifact `oasgen-validate-<layer>-<version>` (snapshots, controller logs, fake
request logs, events and `summary.txt`), also when it fails. A FAIL line names the expectation; the artifact holds the evidence.
A line `INSTRUMENT FAILED` means a capture was empty and the result is not interpretable; it is never read as a pass.

Two lines are information, not failures: `ifv`'s `F2c-null: dry-run rc=1 -> REFUSED` records that the apiserver rejects a null
value, and the `F2a`/`F2b` lines record what it admits.

A failing expectation on a new release is a finding about that release. Before changing a harness, check the release notes of
the oasgen-provider version for an intended behaviour change, and report the difference upstream rather than relaxing the check.

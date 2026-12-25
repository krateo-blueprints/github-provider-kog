# github-provider-kog

Manage GitHub from Kubernetes. This package adds 34 kinds in the group `github.krateo.io`: repositories,
branches, files, pull requests, teams, members, webhooks, environments, rulesets, branch protection,
Actions variables, custom properties and more. You write a resource, and GitHub is kept as you wrote it.

It ships no image and no program of its own. It holds one `RestDefinition` and one trimmed OpenAPI document
per kind. oasgen-provider turns each into a definition and one small controller.

## What must exist first

| What | Why |
|---|---|
| Krateo core-provider | installs this package from a `CompositionDefinition` |
| oasgen-provider **1.14.0 or newer** | generates the kinds and their controllers |
| a Secret with a GitHub token | the controllers sign in with it; create it yourself, the package never does |

The package installs without the Secret, but no resource works until it exists. What the token must be allowed to
do depends on the kinds you use:
[permissions per kind](https://github.com/krateo-blueprints/github-provider-kog/blob/main/docs/usage.md#provision-the-token-and-the-configuration-crs).

```console
kubectl create secret generic git-provider-credentials -n krateo-system --from-literal=token=<GITHUB_TOKEN>
```

## Install

Two packages, in this order, always at the same version:

1. **github-provider-kog** (this one): the kinds.
2. **github-provider-kog-config**: tells the kinds which Secret to use. Its kinds don't exist until this package is
   Ready, so it can't go first.

```yaml
apiVersion: core.krateo.io/v1alpha1
kind: CompositionDefinition
metadata:
  name: github-provider-kog
  namespace: krateo-system
spec:
  chart:
    url: oci://ghcr.io/krateo-blueprints/charts/github-provider-kog
    version: <version>
```

When it is Ready, create the composition. The version in `apiVersion` is the package version with dashes, for example
`v1-2-3` for 1.2.3:

```yaml
apiVersion: composition.krateo.io/<version-with-dashes>
kind: GithubProviderKog
metadata:
  name: github-provider-kog
  namespace: krateo-system
spec:
  kinds: [Repository, PullRequest]
```

| Value | Default | Meaning |
|---|---|---|
| `kinds` | empty = all 34 | which kinds to add; each one runs one controller pod |
| `githubBaseUrl` | empty = github.com | API address of a GitHub Enterprise instance |
| `resourceGroup` | `github.krateo.io` | API group of the kinds |

It's ready when every `RestDefinition` is: `kubectl get restdefinitions -n krateo-system`.

## Remove

Remove in the reverse order, and wait for each step to finish:

1. Your own GitHub resources. **Deleting a `Repository` deletes the repository on GitHub.** To keep it, first annotate the
   resource with `krateo.io/deletion-policy: orphan`.
   A `RepoContent` (a file) can't be deleted on GitHub by oasgen-provider up to and including 1.22.0
   ([issue 1377](https://github.com/krateo-platformops/oasgen-provider/issues/1377)): it stays in deletion. Annotate it with
   `krateo.io/deletion-policy: orphan` and delete it; then remove the file on GitHub yourself, or with its repository.
2. The composition of github-provider-kog-config.
3. The composition of github-provider-kog.
4. Both `CompositionDefinition`s.

**If you deleted the composition of github-provider-kog while a GitHub resource still existed:** the removal waits, and the
resource can't be deleted any more either (`failed to download file: getting configmap ... not found`). Create the
composition again with the same values. Everything then finishes by itself after a few minutes. Don't remove finalizers by
hand: the object on GitHub would stay without anyone managing it
([issue 1378](https://github.com/krateo-platformops/oasgen-provider/issues/1378)).

### What stays

No program, no access right and no GitHub resource definition stays. These objects do, and they do nothing on their own:

| Stays | Name |
|---|---|
| one configuration definition (CRD) per kind you had | `<kind>configurations.github.krateo.io` |
| a rule that writes a version label on GitHub resources, in two parts | `MutatingAdmissionPolicy` and `MutatingAdmissionPolicyBinding` `krateo-oas-version-github-krateo-io` |
| an entry Kubernetes makes itself while a definition in the group exists | `APIService` `v1alpha1.github.krateo.io` |

oasgen-provider creates the first two and doesn't remove them
([issue 1375](https://github.com/krateo-platformops/oasgen-provider/issues/1375)). If you install the package again, they are
used again. Your token Secret stays too, because you created it.

To remove them as well, once no other package uses the group `github.krateo.io`. This also deletes every configuration
object you still have in it:

```console
kubectl get crd -o name | grep 'configurations.github.krateo.io' | xargs kubectl delete
kubectl delete mutatingadmissionpolicybinding,mutatingadmissionpolicy krateo-oas-version-github-krateo-io
```

## More

[All kinds, examples and permissions](https://github.com/krateo-blueprints/github-provider-kog/blob/main/docs/index.md) ·
[Upgrading](https://github.com/krateo-blueprints/github-provider-kog/blob/main/docs/upgrading.md)

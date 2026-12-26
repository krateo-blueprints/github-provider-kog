# github-provider-kog

Manage GitHub from Kubernetes. This package adds 35 kinds in the group `github.krateo.io`: repositories,
branches, files, pull requests, teams, members, webhooks, environments, rulesets, branch protection,
Actions variables, custom properties and more. You write a resource, and GitHub is kept as you wrote it. One kind,
`OrgInfo`, only reads: it looks up an organization's numeric id.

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
| `kinds` | empty = all 35 | which kinds to add; each one runs one controller pod. `OrgPropertyInfo` (read only: the names of an organization's custom properties) is one more that only a list naming it adds, and it needs oasgen-provider 1.25.0 or later |
| `githubBaseUrl` | empty = github.com | API address of a GitHub Enterprise instance |
| `resourceGroup` | `github.krateo.io` | API group of the kinds |
| `checkExistingInstallation` | `true` | refuse to install a kind that another installation already owns; `false` only for an account that may not read CRDs and RestDefinitions |

It's ready when every `RestDefinition` is: `kubectl get restdefinitions -n krateo-system`.

### One installation per cluster

Install this package **once per kind and cluster**. A second copy that asks for a kind another live installation already owns is
refused when it is rendered, with the sentence *"github-provider-kog is already installed in this cluster for one or more of these
kinds"*, and nothing of it is created. Use the existing installation and delete the new composition, or give the new one other
`kinds`. Before this check, a refused second copy stayed behind and deleting it damaged the first one.

Whoever installs needs to read CustomResourceDefinitions and RestDefinitions across the cluster (Krateo works this out by itself). An
account that may not: set `checkExistingInstallation: false`, on install and on every upgrade.

**If you already have a refused second copy of 0.27.2 or older, don't just delete it.** That damages the first copy. Follow
[these steps](https://github.com/krateo-blueprints/github-provider-kog/blob/main/docs/usage.md#removing-an-existing-refused-second-copy).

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

### If a resource is stuck in deletion

This happens when the composition of github-provider-kog was deleted while a GitHub resource still existed. Krateo then waits
5 minutes for the resource.

- **Within the 5 minutes:** delete the resource. Everything then finishes by itself.
- **After that,** Krateo has removed the rest of the package, and the resource says
  `configmaps "github-provider-kog-abc123-repository" not found`
  ([issue 1378](https://github.com/krateo-platformops/oasgen-provider/issues/1378)). Continue as follows.

The controller needs that ConfigMap to delete the object on GitHub. Give it back under exactly that name. The part before the kind is the release name, here
`github-provider-kog-abc123`; use your version and your kind:

```console
helm template github-provider-kog-abc123 oci://ghcr.io/krateo-blueprints/charts/github-provider-kog --version <version> \
  -n krateo-system --set 'kinds={Repository}' -s templates/configmap-repository.yaml | kubectl apply -f -
```

The controller also needs the configuration the resource refers to (`<Kind>Configuration`) and the Secret with the token. If you
have removed them already, its message names them first, one after the other: create them again as well. After some minutes
the resource is gone, and the removal finishes by itself. Then delete what you gave back:

```console
kubectl delete configmap -n krateo-system github-provider-kog-abc123-repository
```

Creating the composition again is not a dependable way out. Don't remove finalizers by hand: the object on GitHub would
stay without anyone managing it.

### What stays

No program, no access right and no GitHub resource definition stays. These objects do, and they do nothing on their own:

| Stays | Name |
|---|---|
| one configuration definition (CRD) per kind you had | `<kind>configurations.github.krateo.io` |
| a rule that writes a version label on GitHub resources, in two parts | `MutatingAdmissionPolicy` and `MutatingAdmissionPolicyBinding` `krateo-oas-version-github-krateo-io` |
| an entry Kubernetes makes itself while a definition in the group exists | `APIService` `v1alpha1.github.krateo.io` |
| one Secret per kind, with oasgen-provider 1.22.0 or later | `<release>-<kind>-controller-digest-key` |
| one Lease per kind | `<kinds>-github.krateo.io-v1alpha1` |
| one Lease per installed package and version | `v<version>.githubproviderkogs.composition.krateo.io`, `v<version>.githubproviderkogconfigs.composition.krateo.io` |

oasgen-provider and its controllers create all but the third and the last, and don't remove them
([issue 1375](https://github.com/krateo-platformops/oasgen-provider/issues/1375)). The last one comes from the controller with which
core-provider installs a package. If you install the package again, the
definitions, the rule and the Leases are used again. The Secrets hold a random key with which a controller notices that a Secret
value has changed. They are no credentials, and a new installation makes new ones. Your token Secret stays too, because you
created it.

To remove them as well, once no other package uses the group `github.krateo.io`. This also deletes every configuration
object you still have in it:

```console
kubectl get crd -o name | grep 'configurations.github.krateo.io' | xargs kubectl delete
kubectl delete mutatingadmissionpolicybinding,mutatingadmissionpolicy krateo-oas-version-github-krateo-io
kubectl get lease -n krateo-system -o name \
  | grep -E -- '-github\.krateo\.io-|\.githubproviderkog(config)?s\.composition\.krateo\.io$' | xargs kubectl delete -n krateo-system
```

The Secrets of this installation begin with its release name, for example `github-provider-kog-abc123`. Delete only those: other
providers use the same ending.

```console
kubectl get secret -n krateo-system -o name | grep '/github-provider-kog-abc123-.*-controller-digest-key$' \
  | xargs kubectl delete -n krateo-system
```

## More

[All kinds, examples and permissions](https://github.com/krateo-blueprints/github-provider-kog/blob/main/docs/index.md) ·
[Upgrading](https://github.com/krateo-blueprints/github-provider-kog/blob/main/docs/upgrading.md)

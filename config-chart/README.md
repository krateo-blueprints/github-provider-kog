# github-provider-kog-config

Tells the kinds of **github-provider-kog** which Secret holds the GitHub token. It creates one
`<Kind>Configuration` per kind you list, by default for `Repository` and `PullRequest`. Your GitHub resources then
refer to it by name:

```yaml
spec:
  configurationRef:
    name: github-blueprints-config
```

It contains no token and no program. It only names the Secret.

## What must exist first

| What | Why |
|---|---|
| **github-provider-kog**, same version, installed and Ready | it brings the `<Kind>Configuration` kinds; without them this package can't be installed |
| every kind you list in `kinds` | must also be in the `kinds` of github-provider-kog |
| the Secret with the token, in the same namespace | create it yourself, this package never does |

```console
kubectl create secret generic git-provider-credentials -n krateo-system --from-literal=token=<GITHUB_TOKEN>
```

## Install

```yaml
apiVersion: core.krateo.io/v1alpha1
kind: CompositionDefinition
metadata:
  name: github-provider-kog-config
  namespace: krateo-system
spec:
  chart:
    url: oci://ghcr.io/krateo-blueprints/charts/github-provider-kog-config
    version: <version>
```

When it is Ready, create the composition. The version in `apiVersion` is the package version with dashes, for example
`v1-2-3` for 1.2.3:

```yaml
apiVersion: composition.krateo.io/<version-with-dashes>
kind: GithubProviderKogConfig
metadata:
  name: github-provider-kog-config
  namespace: krateo-system
spec:
  kinds: [Repository, PullRequest]
```

| Value | Default | Meaning |
|---|---|---|
| `kinds` | `[Repository, PullRequest]` | the kinds to create a configuration for |
| `configurationName` | `github-blueprints-config` | the name your resources refer to |
| `secretName` | `git-provider-credentials` | the Secret with the token |
| `secretKey` | `token` | the key inside that Secret |
| `resourceGroup` | `github.krateo.io` | must be the same as in github-provider-kog |

A second copy of this package in another namespace is allowed: it only creates configurations there, for the kinds that already exist.
It is github-provider-kog that must be installed once per kind and cluster.

**How to see that it worked:** the composition shows `Synced: True` and `Ready: Unknown` with the reason `ZeroEvidence`. That is
the end state and not a fault. The configurations have no status of their own, so Krateo has nothing to judge, and counts
the package as healthy.

## Remove

Remove this package **before** github-provider-kog, and your own GitHub resources before both: they need the
configuration to sign in, also when they are deleted. First delete the composition, then the `CompositionDefinition`.

### What stays

Nothing from this package. Your token Secret stays, because you created it. The definitions of the configuration kinds
belong to github-provider-kog; its README says what stays there.

## More

[Documentation](https://github.com/krateo-blueprints/github-provider-kog/blob/main/docs/index.md)

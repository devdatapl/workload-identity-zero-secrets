# workload-identity-zero-secrets

**No long-lived secrets between machines.** This repository replaces client secrets and
stored keys with identity federation on Azure, and makes the remaining machine identities
visible:

1. **CI/CD → Azure** without secrets: GitHub Actions OIDC tokens are exchanged for Entra ID
   tokens of user-assigned managed identities, scoped by repository *and* GitHub environment.
2. **Pods → Azure** without secrets: AKS workload identity, one managed identity per workload,
   Key Vault access scoped to single secrets.
3. **Inventory** of the identities that still use secrets: a read-only tool (and weekly
   workflow) that finds long-lived secrets, secrets without an owner, expiring credentials and
   secrets that are no longer needed because federation already exists.

![Output of the checks in workload-identity-zero-secrets](docs/images/demo.png)

*Terraform, manifests and the inventory tool are checked on every push. From the CI log, shortened.*

## Why

Non-human identities (service principals, CI credentials, API keys) usually outnumber human
accounts by far, yet they rarely have an owner, an expiry policy or a review process. A client
secret in a CI variable is valid from anywhere on the internet until someone rotates it.
A federated credential is not a secret: it is a trust rule ("tokens from this issuer, for this
subject"), and every token it produces lives for minutes.

| | Client secret in CI / Kubernetes Secret | Federation (this repo) |
|---|---|---|
| What can leak | the secret itself, usable anywhere | nothing long-lived |
| Lifetime | months to years | token: about one hour |
| Rotation | manual, often forgotten | not needed |
| Scope | whoever holds the secret | one repo + environment, or one service account |
| Audit | "the service principal did it" | subject in the sign-in log shows which workflow / pod |

## How the trust is set up

```mermaid
sequenceDiagram
    participant GH as GitHub Actions job<br/>(environment: prod)
    participant E as Entra ID
    participant ARM as Azure Resource Manager
    GH->>GH: request OIDC token<br/>sub = repo:owner/azure-terraform-platform:environment:prod
    GH->>E: token exchange for client_id of id-gh-terraform-apply-prod
    E->>E: federated credential matches issuer + subject + audience?
    E-->>GH: access token (~1 h)
    GH->>ARM: terraform apply
```

Pods work the same way: the AKS OIDC issuer signs the projected service-account token
(`sub = system:serviceaccount:shop-dev:shop-api`), the workload identity webhook injects it,
and the Azure SDK in the pod exchanges it.

## Repository layout

```
github-oidc/            bootstrap: identities for the Terraform pipeline and the inventory job
workload-identities/    one managed identity per workload, federated with the AKS issuer
inventory/              read-only machine identity inventory (Microsoft Graph)
k8s/                    ServiceAccount, SecretProviderClass, deployment example
```

## Design decisions

**Managed identities instead of app registrations for CI.** An app registration can still get
a client secret added "for a quick test"; a user-assigned managed identity cannot have one at
all. Secret-less is enforced by construction, not by policy.

**Federation bound to GitHub environments, not branches.** The apply identity for prod trusts
`environment:prod` only. That environment has required reviewers, so the token for prod exists
only after a human approved that specific run. A workflow change in a pull request cannot
obtain it. Plan identities are separate and read-only (plus state lock and AKS cluster user,
which `terraform plan` needs).

**Constrained RBAC delegation instead of User Access Administrator.** The platform must create
role assignments (AcrPull, Network Contributor, Key Vault Administrator). User Access
Administrator would let the pipeline grant itself Owner. Instead it gets *RBAC Administrator*
with an ABAC condition that allows assigning and removing exactly these three roles.

**One identity per workload, secrets scoped individually.** Role assignments are made on
`<vault>/secrets/<name>`, not on the vault, so a compromised pod can read only its own secrets,
and the sign-in logs show which workload accessed what.

**Inventory as a separate, read-only step.** Federation solves new workloads; existing
applications with secrets remain. The inventory tool makes them visible and prioritised:
`high` for long-lived secrets or secrets without an owner, `medium` for expiring credentials
or secrets next to existing federation, `low` for expired leftovers. The assessment logic is a
pure function with tests on a fixture, so it runs offline in CI; only data collection needs
the tenant (`Application.Read.All`, granted to the inventory identity by Terraform).

## Bootstrap order

1. `azure-terraform-platform/bootstrap/bootstrap-state.sh` (state storage).
2. `github-oidc/` applied once by a human with `az login`; its output goes into GitHub
   *variables* (client IDs are identifiers, not secrets).
3. `azure-terraform-platform` runs from its pipeline.
4. `workload-identities/` with the cluster's OIDC issuer URL and the Key Vault ID.

## Limitations

- The inventory sees app registrations and their credentials, but not *usage*: without sign-in
  activity it cannot tell whether a secret is still used. The next step is to add service
  principal sign-in activity (Microsoft Graph reports API) to flag unused identities.
- `github-oidc/` itself is applied with a human identity once. That is the remaining trust
  anchor; it should be a privileged, MFA-protected, audited role.
- The ABAC condition limits *which roles* can be assigned, not *to whom*; restricting principal
  types is possible but omitted for readability.
- Federation trusts GitHub's OIDC issuer. If an attacker controls a workflow that runs in the
  trusted environment, they get the token; protected environments and CODEOWNERS on workflow
  files are therefore part of the security model.

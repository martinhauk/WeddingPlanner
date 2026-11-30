# Architecture decision records

An ADR records one architectural decision: the context, the decision, and its consequences. ADRs
are short and immutable once accepted. To change a decision, write a new ADR that supersedes the old
one, and set the old one's status to `Superseded by ADR NNNN`.

## Writing an ADR

1. Copy [`0000-template.md`](0000-template.md) to `NNNN-short-title.md` with the next free number.
2. Fill in every section. Keep it to about a page; link to docs for details.
3. Add it to the index below in the same PR that implements (or proposes) the decision.
4. No personal data: describe deployments generically ([repo hygiene](../conventions/repo-hygiene.md)).

## Index

| ADR                                                                | Decision                                                                         | Status                          |
| ------------------------------------------------------------------ | -------------------------------------------------------------------------------- | ------------------------------- |
| [0001](0001-hosting-azure-static-web-apps.md)                      | Host on Azure Static Web Apps Free with a managed .NET 10 isolated API           | Superseded by ADR 0014, 0016    |
| [0002](0002-azure-table-storage.md)                                | Store runtime data in Azure Table Storage                                        | Amended by ADR 0014             |
| [0003](0003-private-instance-repo-baked-at-build.md)               | Content and config in a private instance repo, baked into the static build       | Superseded by ADR 0015          |
| [0004](0004-environments-e2e-test-production.md)                   | Build once, promote through e2e → test → production                              | Amended by ADR 0012, 0014, 0018 |
| [0005](0005-feature-flags-per-environment.md)                      | Per-environment feature flags enforced in UI and API                             | Amended by ADR 0017             |
| [0006](0006-azure-regions.md)                                      | Data in germanywestcentral, Static Web Apps in westus2 (was westeurope)          | Amended by ADR 0014             |
| [0007](0007-biome-for-lint-and-format.md)                          | Biome v2 for linting and formatting TS/JS                                        | Accepted                        |
| [0008](0008-azurite-via-docker-compose.md)                         | Azurite via docker compose for storage integration tests                         | Accepted                        |
| [0009](0009-merge-policy.md)                                       | Lead agent squash-merges after green CI and reviewer-agent approval              | Superseded by ADR 0010          |
| [0010](0010-working-process.md)                                    | Every change through a PR, CI gates every deploy, the owner merges               | Amended by ADR 0013             |
| [0011](0011-client-ip.md)                                          | No client-IP header on the managed API; rate limits trust no header              | Amended by ADR 0014             |
| [0012](0012-production-off-until-first-customer.md)                | No live customer yet: production off, e2e and test on the fictional couple       | Amended by ADR 0018             |
| [0013](0013-every-change-starts-from-an-open-issue.md)             | Every change starts from an open issue; required `pr-policy` check               | Accepted                        |
| [0014](0014-one-central-platform-with-cloudflare-edge.md)          | One central platform; Cloudflare edge in front of the .NET API in Germany        | Accepted                        |
| [0015](0015-runtime-publishing-replaces-the-bake.md)               | Runtime publishing (draft, preview, publish, pointer flip) replaces the bake     | Accepted                        |
| [0016](0016-couples-sign-in-with-our-own-openid-connect-client.md) | Couples sign in through our own OpenID Connect client; accounts in Table Storage | Accepted                        |
| [0017](0017-passes-and-site-settings-are-runtime-data.md)          | Passes, site lifecycle and site settings are runtime data                        | Accepted                        |
| [0018](0018-private-beta-on-test-public-beta-on-production.md)     | Private beta on test, public beta on production                                  | Accepted                        |

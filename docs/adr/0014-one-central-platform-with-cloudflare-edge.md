# ADR 0014: One central platform; Cloudflare edge in front of the .NET API in Germany

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** product owner
- **Supersedes:** [ADR 0001](0001-hosting-azure-static-web-apps.md) for couples' sites
- **Amends:** [ADR 0002](0002-azure-table-storage.md), [ADR 0004](0004-environments-e2e-test-production.md), [ADR 0006](0006-azure-regions.md), [ADR 0011](0011-client-ip.md)

## Context

The goal is a paid self-service product for many couples ([ADR 0012](0012-production-off-until-first-customer.md)).
The design round of 2026-11-28 compared how wedding-website platforms deliver sites and what Azure
allows (all limits as of that date):

- Every platform observed runs **one multi-tenant app** that resolves the couple from the host name
  (or path) and reads the site as data. None builds or deploys per couple.
- Static Web Apps allows 10 Free apps per subscription (3 couples, because each couple uses three
  environments), 2 custom domains per app, no wildcard domains, and costs about $9 per app on
  Standard. A content change is a 13-minute deploy.
- Azure Front Door can serve wildcard domains, but costs about €31 a month from day one, needs a
  manual DNS revalidation of its wildcard certificate, and is excluded from Microsoft's EU Data
  Boundary like any global edge.
- Cloudflare Workers with Static Assets and R2 cost about €5 a month, renew certificates by
  themselves, can be tested locally, and have no egress fees. Cloudflare is a US company: data
  processing agreement and EU-US Data Privacy Framework apply.

## Decision

- **One central platform per environment** (e2e, test, production). A couple is a `siteId` and
  storage keys, not a deployment, resource group, repo or pipeline run.
- **Edge:** a Cloudflare Worker with Static Assets serves every couple site under
  `https://<slug>.<sites-domain>` (a registrable domain separate from the app and editor domain).
  It resolves host to site to live version, reads the published version from an **R2 bucket in the
  EU jurisdiction**, injects title, preview tags, theme and site JSON into one shared React shell,
  serves photo variants scoped to the host's site, and proxies `/api/*` to the API with an
  HMAC-signed context. No Azure call sits on the first-paint path (keeps ADR 0003's rule). The
  host pointer lives in R2 (strongly consistent), not in Workers KV, whose changes take 60 s or
  more to appear worldwide and would break the publish and rollback targets.
- **Edge-to-API trust (risky path, independent review):** the HMAC covers method, path, query,
  `siteId`, host, the guest's address, a nonce, a timestamp and a body hash; timestamps within ±60 s, replay rejected through a
  nonce kept in Table Storage (Flex scales out to several instances); two accepted keys for
  rotation, secrets in Key Vault and Worker secrets. The signature is checked in middleware before
  any function, because the Function App's default host stays publicly reachable (`/api/health`
  is the only unsigned route). The Worker strips client-sent copies of the context headers. The app host (editor, dashboard,
  sign-in and its callback) goes through the same Worker, so those routes arrive signed too; their
  context carries no tenant. The
  guest's address (`CF-Connecting-IP`) travels inside the signed context and is the trusted source
  for per-client rate limits ([ADR 0011](0011-client-ip.md) allowed this behind a proxy that
  overwrites it).
- **API:** the .NET 10 isolated Functions app moves from SWA-managed Functions to its own Function
  App on **Flex Consumption in Germany West Central**. It trusts the tenant only from the signed
  edge context for guest routes; for couple routes (editor, dashboard) it comes from the session's
  membership for the `siteId` in the route, never from a client-supplied id alone. Editor and
  sign-in routes are served on the app host only, so the host-only session cookie can never reach a
  couple-site host.
- **Data:** Azure Table Storage (PartitionKey = `siteId`) and Blob Storage in Germany West Central
  ([ADR 0002](0002-azure-table-storage.md) stays), reached by managed identity (Flex has one), no
  connection string. [ADR 0017](0017-passes-and-site-settings-are-runtime-data.md) replaces
  ADR 0002's per-deployment cap and retention rule.
- **Locations are parameters,** never hard-coded: Bicep `dataLocation`, bucket jurisdiction per
  environment. Rule: Germany where possible, else EU, else ask the owner.
- **Privacy wording:** "stored in Germany/EU, delivered through a global network, no trackers, no
  third-party requests". Requests in transit are handled at the Cloudflare data centre nearest the
  guest; pinning that to the EU needs Cloudflare Enterprise and is not done (owner, 2026-11-30).
- **Zone features that can add scripts, cookies or third-party requests stay off** (email obfuscation, Rocket Loader,
  Always Online, Speed Brain, Bot Fight Mode, Web Analytics, Zaraz); a bootstrap script sets them, a
  drift check and a Playwright test prove it.
- **Tenant isolation is tested:** a reflection test requires every API function to declare its
  tenancy kind; another tenant's ids give 404; missing, forged or replayed signatures give 403.
- **Environments stay** (ADR 0004). e2e and test are pooled stacks with their own cheap sites
  domain each, because Universal SSL covers one subdomain level only. After the instance repos are
  retired ([ADR 0015](0015-runtime-publishing-replaces-the-bake.md)) e2e and test serve the demo
  sites (Anna & Ben and a second fictional couple) plus whatever couples sign up on test.

## Consequences

- Subdomains for any number of couples cost one wildcard DNS record, no per-couple resources.
- A second vendor (account, API tokens without OIDC, DPA, outage risk: Cloudflare had a global
  outage on 2025-11-18). The sites domain's DNS also lives there.
- Flex Consumption scales to zero: the first API call after idle waits for a cold start; guest
  pages are unaffected. One always-ready 512 MB instance (about €5.90 a month) removes it; the spike
  decides.
- The per-couple SWA stacks, instance repos and bootstrap are retired after the skeleton passes.
- **Spike gate (2-3 days):** wildcard TLS, routing by host, link cards in WhatsApp, iMessage,
  Signal and Telegram, LCP at most 2.5 s on Slow 4G, publish to live (pointer propagation) at most
  5 s, cache purge by tag works for Worker responses, zero third-party requests, cold start
  measured, hosting at most about €17 a month. If a must-have fails, the edge
  becomes Azure Front Door with Blob pages; API, data model and renderer stay identical. The plan,
  thresholds and decision rule are in the [edge spike runbook](../runbooks/edge-spike.md).
- If beta couples say "processed only in Germany" decides their purchase, the exit is one Azure web
  server in Germany with our own wildcard certificate and no CDN.

## Alternatives considered

- **One SWA per couple (today):** quotas, no wildcard, price, 13-minute changes.
- **One pooled SWA:** 2 (Free) or 6 (Standard) custom domains, no wildcard.
- **Azure Front Door + Blob pages (fallback):** about €31 a month fixed, certificate revalidation on
  the critical path, rules testable only when deployed; same EU Data Boundary exclusion.
- **Vercel or Next.js server rendering:** a framework migration and cold starts for no gain here.

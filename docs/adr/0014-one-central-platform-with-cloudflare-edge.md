# ADR 0014: One central platform; Cloudflare edge in front of the .NET API in Germany

- **Status:** Accepted (the edge choice is confirmed or reversed by the spike, see Consequences)
- **Date:** 2026-11-30
- **Deciders:** product owner
- **Supersedes:** [ADR 0001](0001-hosting-azure-static-web-apps.md) for couples' sites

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
  HMAC-signed context. No Azure call sits on the first-paint path (keeps ADR 0003's rule).
- **API:** the .NET 10 isolated Functions app moves from SWA-managed Functions to its own Function
  App on **Flex Consumption in Germany West Central**. It trusts the tenant only from the signed
  edge context.
- **Data:** Azure Table Storage (PartitionKey = `siteId`) and Blob Storage in Germany West Central
  ([ADR 0002](0002-azure-table-storage.md) stays).
- **Locations are parameters,** never hard-coded: Bicep `dataLocation`, bucket jurisdiction per
  environment. Rule: Germany where possible, else EU, else ask the owner.
- **Privacy wording:** "stored in Germany/EU, delivered through a global network, no trackers, no
  third-party requests". Requests in transit are handled at the Cloudflare data centre nearest the
  guest; pinning that to the EU needs Cloudflare Enterprise and is not done (owner, 2026-11-30).
- **Zone features that inject scripts or cookies stay off** (email obfuscation, Rocket Loader,
  Always Online, Speed Brain, Bot Fight Mode, Web Analytics, Zaraz); a bootstrap script sets them, a
  drift check and a Playwright test prove it.
- **Tenant isolation is tested:** a reflection test requires every API function to declare its
  tenancy kind; another tenant's ids give 404; missing, forged or replayed signatures give 403.
- **Environments stay** (ADR 0004). e2e and test are pooled stacks with their own cheap sites
  domain each, because Universal SSL covers one subdomain level only.

## Consequences

- Subdomains for any number of couples cost one wildcard DNS record, no per-couple resources.
- A second vendor (account, API tokens without OIDC, DPA, outage risk: Cloudflare had a global
  outage on 2025-11-18). The sites domain's DNS also lives there.
- Flex Consumption scales to zero: the first API call after idle waits for a cold start; guest
  pages are unaffected. One always-ready instance (about €5.90 a month) removes it; the spike
  decides.
- The per-couple SWA stacks, instance repos and bootstrap are retired after the skeleton passes.
- **Spike gate (2-3 days):** wildcard TLS, routing by host, link cards in WhatsApp, iMessage,
  Signal and Telegram, LCP at most 2.5 s on Slow 4G, publish to live at most 5 s, zero third-party
  requests, cold start measured, hosting at most about €17 a month. If a must-have fails, the edge
  becomes Azure Front Door with Blob pages; API, data model and renderer stay identical.
- If beta couples say "processed only in Germany" decides their purchase, the exit is one Azure web
  server in Germany with our own wildcard certificate and no CDN.

## Alternatives considered

- **One SWA per couple (today):** quotas, no wildcard, price, 13-minute changes.
- **One pooled SWA:** 2 (Free) or 6 (Standard) custom domains, no wildcard.
- **Azure Front Door + Blob pages (fallback):** about €31 a month fixed, certificate revalidation on
  the critical path, rules testable only when deployed; same EU Data Boundary exclusion.
- **Vercel or Next.js server rendering:** a framework migration and cold starts for no gain here.

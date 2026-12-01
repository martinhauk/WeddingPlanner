# Runbook: the edge spike (decides ADR 0014)

A 2-3 day spike that decides whether the edge of the central platform is **Cloudflare** (Workers with
Static Assets, R2 in the EU jurisdiction, in front of the .NET API on Azure Functions Flex
Consumption in Germany West Central) or the fallback **Azure Front Door with Blob pages**
([ADR 0014](../adr/0014-one-central-platform-with-cloudflare-edge.md), spike gate in its
Consequences; related: [ADR 0015](../adr/0015-runtime-publishing-replaces-the-bake.md), tracker
issue #132).

Audience: the owner (experienced with Azure, .NET and React, **new to Cloudflare**) and the agents who
build the experiments. The spike produces **evidence, not product code**: every experiment has a way
to run it, a pass/fail threshold and a place to record the result, and the last section turns the
results into one decision.

**Privacy (public repo).** Everything here uses placeholders: `<sites-domain>`, `<app-domain>`,
`<account-id>`, `<zone-id>`, `<bucket>`, `<function-app>`. Real domains, hostnames, account and zone
ids, tokens, emails and screenshots of real accounts never go into this repo, an issue, a PR, a CI
log or a chat. Results are recorded as numbers and verdicts only; raw artifacts (Lighthouse JSON, HAR
files, screenshots) stay on the owner's machine ([ADR 0013](../adr/0013-every-change-starts-from-an-open-issue.md)
and [repo hygiene](../conventions/repo-hygiene.md) apply as always). Fictional sites only: Anna & Ben
(`anna-ben`) and a second fictional couple (`clara-david`).

**How sure are the Cloudflare facts?** Facts below are linked to the official docs, which were read
on 2026-12-01. Anything marked **(verify)** is not stated clearly in the docs or comes from general
experience: the spike must confirm it, and the result goes into the table. Cloudflare dashboard
labels change often; where a name is given, trust the docs page over this file.

## At a glance

| Item              | Value                                                                                                  |
| ----------------- | ------------------------------------------------------------------------------------------------------ |
| Time box          | 3 working days; stop and decide on the evening of day 3 even if a nice-to-have is open                 |
| Output            | the [ADR 0014 result table](#adr-0014-result-table) filled in, plus the [decision](#decision-rule)     |
| Code              | throwaway branch only, nothing reaches `main` ([layout](#throwaway-branch-layout))                     |
| Must-pass         | E1, E2, E3, E4 (four apps), E5, E6, E7, E8, E10, E11                                                   |
| Decides a setting | E9 (always-ready instance yes or no); E12 gates the budget                                             |
| Needs the owner   | prerequisites, E1 (DNS check), E4 (link cards on real phones), E9 (leave probes running), the decision |

## Contents

1. [Prerequisites the owner provides](#1-prerequisites-the-owner-provides)
2. [Throwaway branch layout](#2-throwaway-branch-layout)
3. [Plan and time box](#3-plan-and-time-box)
4. [Recording results](#4-recording-results)
5. [Experiments E0 to E12](#5-experiments)
6. [ADR 0014 result table](#adr-0014-result-table)
7. [Decision rule](#decision-rule)
8. [Clean-up](#clean-up)
9. [Sources](#sources)

## 1. Prerequisites the owner provides

Nothing in this list is done by an agent. The owner stores every secret in a password manager and
hands agents environment variables for the working session, never a chat message, issue or file in
the repo. Never give an agent the **Global API Key**; only scoped tokens.

| #   | Prerequisite                                                                                                                                                                                                                                                                                                                                                                                                                                                         | How to check it                                                                                                                                                               |
| --- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| P1  | A Cloudflare account (done), 2FA on                                                                                                                                                                                                                                                                                                                                                                                                                                  | dashboard login works                                                                                                                                                         |
| P2  | A **throwaway `.com` domain** (cheap, not used for anything real) added to Cloudflare as a **full setup** zone (Cloudflare nameservers at the registrar). Used as `<sites-domain>`                                                                                                                                                                                                                                                                                   | zone status "Active"; `dig NS <sites-domain>` returns Cloudflare nameservers                                                                                                  |
| P3  | **Workers Paid** plan on the account ($5 a month minimum, [pricing](https://developers.cloudflare.com/workers/platform/pricing/))                                                                                                                                                                                                                                                                                                                                    | dashboard, Workers & Pages, plan shows Paid                                                                                                                                   |
| P4  | **Two R2 buckets with the EU jurisdiction**, created through the dashboard or the API with the jurisdiction set at creation: it **cannot be changed later** ([R2 data location](https://developers.cloudflare.com/r2/reference/data-location/)). Proposed use: `<bucket-sites>` (host pointers, immutable versions, media) and `<bucket-shell>` (hashed shell assets, [ADR 0015](../adr/0015-runtime-publishing-replaces-the-bake.md)). Neutral names, no real names | dashboard shows jurisdiction "European Union"; a Worker binding needs the `jurisdiction` field ([E0](#e0-hello-edge-and-local-development))                                   |
| P5  | **Scoped API tokens**, each with the least rights, optionally IP-restricted and with an expiry date at the end of the spike ([create a token](https://developers.cloudflare.com/fundamentals/api/get-started/create-token/), [R2 tokens](https://developers.cloudflare.com/r2/api/tokens/)): see the token table below                                                                                                                                               | each token verified with the account's token verify call, rights as listed                                                                                                    |
| P6  | An Azure subscription with a **throwaway resource group** for the spike and `az` signed in on the machine that deploys                                                                                                                                                                                                                                                                                                                                               | `az account show` (do not paste the output anywhere)                                                                                                                          |
| P7  | **Flex Consumption in `germanywestcentral` confirmed** (done)                                                                                                                                                                                                                                                                                                                                                                                                        | `az functionapp list-flexconsumption-locations --query "[?name=='germanywestcentral']"` ([how-to](https://learn.microsoft.com/azure/azure-functions/flex-consumption-how-to)) |
| P8  | A phone with **WhatsApp, iMessage, Signal, Telegram** and a Facebook login for the [Sharing Debugger](https://developers.facebook.com/tools/debug/); a second person or account to send links to is helpful                                                                                                                                                                                                                                                          | for [E4](#e4-link-cards-by-hand)                                                                                                                                              |
| P9  | Tools on the build machine: Node 24, pnpm (Homebrew or npm, not corepack), .NET 10 SDK, Azure Functions Core Tools v4, Wrangler ([docs](https://developers.cloudflare.com/workers/wrangler/)), Lighthouse CLI, Chromium and WebKit through the repo's Playwright                                                                                                                                                                                                     | versions pinned exactly in the spike's `package.json`; reason: spike only, removed afterwards ([CLAUDE.md](../../CLAUDE.md#hygiene-rules))                                    |

**Token table** (permission names as the dashboard shows them; verify the exact names when creating
a token, the docs list them under [API token permissions](https://developers.cloudflare.com/fundamentals/api/reference/permissions/)):

| Token           | Used by                               | Rights (least privilege)                                                                                                                           |
| --------------- | ------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| `deploy`        | Wrangler deploys, route and DNS setup | Account: Workers Scripts Edit, Workers R2 Storage Edit; Zone (only `<sites-domain>`): Workers Routes Edit, DNS Edit, Zone Settings Edit            |
| `r2-objects`    | seed, publish and rollback scripts    | R2 token (S3 API) with Object Read & Write, scoped to the two buckets only, use the EU endpoint `https://<account-id>.eu.r2.cloudflarestorage.com` |
| `purge`         | E7                                    | Zone (only `<sites-domain>`): Cache Purge                                                                                                          |
| `settings-read` | E11 drift check                       | Zone (only `<sites-domain>`): Zone Settings Read (plus the read right for bot and analytics settings **(verify)**)                                 |

The owner sets the variables in the shell (`CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`,
`SITES_DOMAIN`, `ZONE_ID`, R2 keys, `AZURE_*`), never in a committed file.

## 2. Throwaway branch layout

The spike lives on its own branch, **`chore-edge-spike`** from `origin/main`, with its **own tracker
issue** (the lead creates it first, ADR 0013). It is **never merged and never opened as a PR for
merging**: `main` receives only (a) the outcome as an ADR 0014 update and (b) a follow-up issue per
thing worth keeping. The branch is public if pushed, so it holds **no real domain, id or token**:
the routes and zone names come from a gitignored local config. Delete the branch and the Azure and
Cloudflare resources when the decision is made ([clean-up](#clean-up)).

```text
apps/edge/                          @weddingplanner/edge-spike (private, throwaway)
├─ wrangler.template.jsonc          committed; ${SITES_DOMAIN}, bucket names, jurisdiction "eu"
├─ wrangler.local.jsonc             GITIGNORED, rendered from the template by scripts/render-config.sh
├─ .dev.vars                        GITIGNORED, Worker secrets for local runs (HMAC keys)
├─ src/
│  ├─ index.ts                      fetch handler: route, inject, proxy
│  ├─ host.ts                       hostname -> pointer object (hosts/<hostname>) -> version
│  ├─ inject.ts                     HTMLRewriter: title, Open Graph tags, site JSON, escaping
│  ├─ sign.ts                       canonical string + HMAC-SHA256 (WebCrypto)
│  └─ proxy.ts                      strips client context headers, signs, forwards /api/*
├─ shell/                           minimal static shell (index.html + hashed assets); the real
│                                   apps/web build is used for E5 so LCP is representative
├─ fixtures/                        two fictional sites (anna-ben, clara-david), hostile strings,
│                                   HMAC test vectors shared with the .NET side
├─ scripts/                         seed-r2, publish, rollback, poll-live, purge, cold-probe,
│                                   zone-settings-check (all read tokens from the environment)
├─ test/                            Vitest (@cloudflare/vitest-pool-workers): inject, sign, host
└─ RESULTS.md                       the experiment log, see "Recording results" (no hostnames)

spike/api/                          minimal .NET 10 isolated Functions app (the "echo" API)
├─ Security/EdgeSignatureMiddleware.cs   verifies the signature before any function runs
├─ Functions/Health.cs, Echo.cs, Ping.cs (Ping reads one Table Storage row by managed identity)
└─ infra/                           az CLI or a small Bicep file for the throwaway Flex app, the
                                    storage account and the nonce table (resource group rg-edge-spike)

spike/guards/                       Playwright specs: no-third-party.spec.ts, link-card-precheck.ts
```

Rules for the branch: no production code is copied in except the built `apps/web` shell; no
personal data; a sample site's text comes from `samples/instance`; commit messages stay
Conventional (`spike: ...` is **not** a type, use `chore(spike): ...`); every script prints status
codes and timings, never hostnames or tokens (mask with `::add-mask::` if run in CI, but the spike
runs locally).

## 3. Plan and time box

| Day | Morning                                                        | Afternoon                                                                 | Evening                                                                                                      |
| --- | -------------------------------------------------------------- | ------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------ |
| 0   | Owner: P1-P9, tracker issue and branch exist                   | E0 skeleton (hello Worker, buckets bound, local run)                      | start the cold-start probe ([E9](#e9-cold-start-of-the-flex-function-after-30-minutes-idle)), it needs hours |
| 1   | E1 wildcard TLS and DNS, E2 routing, E3 injection and escaping | E8 signed proxy, deploy the throwaway Flex app                            | check overnight cold probes                                                                                  |
| 2   | E5 Lighthouse, E6 publish and rollback, E7 purge               | E10 and E11 guards; owner: E4 link cards on phones                        | E9 second probe series (always-ready on)                                                                     |
| 3   | Re-runs of failures, E12 cost projection                       | Fill the result table, apply the decision rule, write the ADR 0014 update | decision with the owner; clean-up                                                                            |

If an experiment fails, first spend at most **one hour** on a documented workaround, then record
"fail" and move on; the decision rule says which fails are fatal.

## 4. Recording results

- **One block per experiment** in `apps/edge/RESULTS.md` on the spike branch, using the template
  below, committed as you go. After each day the lead posts the block verdicts (no hostnames) as a
  comment on the spike's tracker issue.
- **Numbers, not adjectives.** Percentiles over at least the stated sample size; state the vantage
  point as a city or a cloud region, never an address.
- **Raw artifacts** (Lighthouse JSON, HAR, screenshots of link cards) are kept **untracked** on the
  owner's machine under a folder outside the repo; they contain real hostnames.
- The **final table** below is copied into ADR 0014 by the follow-up docs PR.

```text
### E<n> <name>
- Verdict: PASS | FAIL | PASS with workaround | NOT RUN
- Measured: <numbers, sample size, percentile, vantage points>
- Threshold: <copied from this runbook>
- Spike commit: <short SHA>   Date: <yyyy-mm-dd>   Run by: <owner | agent>
- Notes / workaround / cost impact: <free text, no hostnames>
- Artifacts: <local folder name, not committed>
```

## 5. Experiments

Common setup: two fictional hosts, `anna-ben.<sites-domain>` and `clara-david.<sites-domain>`, plus
one unknown host (`nobody.<sites-domain>`). Both sites are seeded in `<bucket-sites>` as
`versions/v1/site.json` and `hosts/<hostname>` (the pointer object).

### E0: hello edge and local development

Why: ADR 0014 claims the edge "can be tested locally". Prove it before building on it.

Run:

1. Create the Worker with Static Assets and both R2 buckets as bindings; the EU buckets need the
   `jurisdiction` field in the binding ([R2 data location](https://developers.cloudflare.com/r2/reference/data-location/)).
   Use the `assets` block with `binding = "ASSETS"` and `run_worker_first` so the Worker sees every
   request ([Static Assets](https://developers.cloudflare.com/workers/static-assets/)); also try
   `not_found_handling = "single-page-application"`.
2. `wrangler dev` with local R2 simulation; run the Vitest suite with the Workers pool
   ([Vitest integration](https://developers.cloudflare.com/workers/testing/vitest-integration/)).
3. Deploy once to a `workers.dev` address and fetch a page.
4. Find the Static Assets limits (file count, file size) on the
   [billing and limitations](https://developers.cloudflare.com/workers/static-assets/billing-and-limitations/)
   page: the docs page for Static Assets itself lists no numbers.

Pass: local dev and local tests run without internet access to Cloudflare (apart from install);
a deploy works; the real `apps/web` build fits the Static Assets limits. Fail: local R2 or the
Static Assets binding cannot be exercised locally. Record: tool versions and the limits found.

### E1: wildcard TLS and DNS for two hosts

Why: couples get `https://<slug>.<sites-domain>` without per-couple resources.

Facts: Universal SSL covers the apex and **first-level** subdomains on a full setup
([Universal SSL](https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/), [limitations](https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/limitations/)),
which is why ADR 0014 uses one level (`<slug>.<sites-domain>`). A proxied wildcard DNS record is
allowed on all plans ([wildcard DNS records](https://developers.cloudflare.com/dns/manage-dns-records/reference/wildcard-dns-records/)).
**Workers Custom Domains do not support wildcard hostnames**
([Custom Domains](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/)),
so the wildcard needs a **route** such as `*.<sites-domain>/*`
([routes](https://developers.cloudflare.com/workers/configuration/routing/routes/)); the routes page
does not say whether one wildcard DNS record is enough to invoke the Worker **(verify, this is the
point of the experiment)**.

Run:

1. In the zone, add one proxied wildcard record `*` (an `A` record to the documentation address
   `192.0.2.1` or a proxied `AAAA` `100::`, **(verify which the docs recommend)**) and the route
   `*.<sites-domain>/*` to the spike Worker. Do not add per-host DNS records.
2. Request `https://anna-ben.<sites-domain>/`, `https://clara-david.<sites-domain>/` and a third,
   never-seen host from a laptop and a phone.
3. Inspect the certificate (`openssl s_client -servername <host> -connect <host>:443 </dev/null`
   or the browser): subject alternative names, issuer, validity, TLS version.
4. Note how long after adding the zone the wildcard certificate was valid (Universal SSL issuance
   can take time **(verify)**), and what happens to an **explicit** DNS record for one host (an
   explicit record wins over the wildcard, which matters for a couple's own subdomain later).

Pass: all three hosts return the Worker's response over a valid certificate that covers
`*.<sites-domain>`, with no per-host DNS record and no manual certificate step; a new, never-seen
slug works immediately. Fail: any host without a valid certificate, or a per-host record or manual
validation is needed. Record: the certificate's SAN list (placeholders), issuance delay, pass per host.

### E2: host to site routing from an R2 pointer

Why: the Worker must resolve host to `siteId` to live version with no Azure call and no KV
([ADR 0014](../adr/0014-one-central-platform-with-cloudflare-edge.md): R2 is strongly consistent,
[consistency](https://developers.cloudflare.com/r2/reference/consistency/)).

Run:

1. Pointer object `hosts/<hostname>` = `{"siteId":"anna-ben","version":"v1"}` in `<bucket-sites>`.
   The Worker reads the pointer, then `versions/v1/site.json` (same bucket), with the host taken
   from the `Host` header, lower-cased and validated against `^[a-z0-9-]{1,63}\.<sites-domain>$`.
2. Cases: both hosts show their own site; an unknown host gives a plain 404 with no site data; the
   apex and `www` are not served as a site; a request with a forged `Host` or `X-Forwarded-Host` is
   ignored; photo and media paths (`/media/<assetId>`) are only served for the host's own site
   (request the other couple's asset through the first host and expect 404); a missing version
   object gives a 5xx page that is **not cached**.
3. Timing: 200 requests per host after warm-up, from the laptop and one more vantage point;
   record the Worker's own `Server-Timing` for the pointer plus document reads.

Pass: all cases correct; added edge time for the two R2 reads p95 at most 100 ms warm (proposed;
the owner's budget is the 2.5 s LCP in E5); no cross-site leakage in any case. Fail: any leakage
(blocking), or p95 above 250 ms. Record: p50 and p95, and whether an in-isolate memo of the pointer
is needed (that is tested in E6; the memo must not break the 5 s target).

### E3: HTMLRewriter injection and escaping tests

Why: per-couple title, description and preview tags must be in the first HTML, and couple-controlled
text on a shared host is otherwise stored XSS ([ADR 0015](../adr/0015-runtime-publishing-replaces-the-bake.md)).

Facts: HTMLRewriter treats content as text and HTML-escapes it by default, and only inserts raw
HTML when `{ html: true }` is passed ([HTMLRewriter](https://developers.cloudflare.com/workers/runtime-apis/html-rewriter/)).
The docs do **not** say that `setAttribute` escapes quotes **(verify, test it)**. The JSON block is
**not** protected by HTMLRewriter's text escaping: it must be escaped by our own serializer
(`<`, `>`, `&`, U+2028, U+2029 as `\u` escapes) as ADR 0015 requires.

Run:

1. The shell has `<title>`, `<meta name="description">`, `og:title`, `og:description`, `og:image`,
   `og:url`, `<link rel="canonical">`, `<html lang>` and
   `<script id="site-data" type="application/json"></script>`. `inject.ts` fills them from the
   site document with `setInnerContent`, `setAttribute` and a text append, never `{ html: true }`.
2. Unit tests (Vitest in the Workers pool) feed a **hostile corpus** through every injected field
   (couple names, title, description, image alt, every free-text field of the document), including:
   - `Anna & Ben </title><script>window.__pwned=1</script>`
   - `</script><script>window.__pwned=1</script>` and `<!--` and `<script` and `]]>` inside the JSON
   - `" onload="window.__pwned=1` and `'><img src=x onerror=window.__pwned=1>` in attribute values
   - `&lt;b&gt;`, `&#x3c;`, `$&`, `$1` (replacement patterns, if any string replace sneaks in)
   - U+2028, U+2029, a lone surrogate, RTL text, emoji, `ß`, a NUL byte, and a 256 KB document
3. Assertions on the **output**, parsed with a real HTML parser (parse5 or jsdom) and not by string
   search: the number of `<script>` elements equals the shell's; no element or attribute appears that
   the shell did not contain; every injected attribute value and text node round-trips to the exact
   input; `JSON.parse` of the `site-data` block deep-equals the input document.
4. Browser check (Chromium and WebKit through Playwright): open both sites with the hostile
   documents and assert `window.__pwned` is undefined and no dialog fired. The page has a CSP that
   allows no inline script (the JSON block is `type="application/json"`, not executable).
5. CPU time per request from `wrangler tail` or the dashboard metrics at 100 requests (feeds E12).

Pass: every case inert in unit and browser tests; the corpus includes at least the six payload
families above; Worker CPU p99 at most 10 ms for a 100 KB document (proposed). Fail: any payload
executes, creates an element or changes an attribute (blocking, and a risky-path finding for the
real build). Record: corpus size, any field that needed a fix, CPU p50 and p99.

### E4: link cards by hand

Why: WhatsApp, iMessage, Signal, Telegram and Facebook read only the first HTML response and run no
JavaScript ([ADR 0015](../adr/0015-runtime-publishing-replaces-the-bake.md)). The owner checks on
real devices; an agent first prepares the page and runs the automated precheck.

Agent precheck (`spike/guards/link-card-precheck.ts`): for each host fetch `/` with the user agents
of the common crawlers (`facebookexternalhit/1.1`, `WhatsApp/2`, `TelegramBot (like TwitterBot)`,
`Twitterbot`, `Slackbot-LinkExpanding`, and a plain browser) and assert HTTP 200 (no challenge, no
403, no redirect to another host), the first HTML contains `og:title`, `og:description`,
`og:image` (an **absolute https URL on the same host**), `og:url`, `og:type`, and
`twitter:card=summary_large_image`; the image answers 200 with a real `Content-Type`, is a JPEG or
PNG of 1200x630 px and **small** (aim at 300 KB or less; WhatsApp is known to drop large images
**(verify the current limit)**); neither response sets a cookie. Bot protection is the usual cause
of a missing card, which is why E11 must be green first.

Owner steps (about 30 minutes), for each app below:

1. Publish a fresh version of `anna-ben` with a recognisable title ("Anna & Ben, test <n>"), a
   description of about 120 characters and the 1200x630 image. **Use a new query string or a new
   slug for every attempt**: apps cache previews per URL (WhatsApp and Telegram hold on to the first
   result, Facebook as well).
2. Paste the link into a chat with yourself or a test contact, **do not send it yet if the app
   offers a preview before sending**, and take a screenshot of the preview (stored locally).
3. Open the same link on a second device or in a second chat to see what the **recipient** sees.
4. Record title, description, image and domain line as shown, and any delay.

| App      | How to check                                                                                                                                                                                                         |
| -------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| WhatsApp | Message-yourself chat or a test group; the preview appears while typing and in the sent message. Fetch happens on WhatsApp's servers **(verify)**, so a blocked crawler shows no card                                |
| iMessage | Messages with a test contact; the card is built on the sender's device **(verify)**, then shown to the recipient. Check light and dark mode                                                                          |
| Signal   | Signal builds the preview on the **sender's** device before sending **(verify)**; check that the card appears while typing and on the recipient's device. Link previews must be enabled in Signal's privacy settings |
| Telegram | Chat with Saved Messages or a test contact; if the old result sticks, refresh through the `@WebpageBot` service **(verify)**                                                                                         |
| Facebook | [Sharing Debugger](https://developers.facebook.com/tools/debug/): "Scrape Again", read the warnings; fix any "inferred property" warnings                                                                            |

Pass: WhatsApp, iMessage, Signal and Telegram each show the correct title, description and image for
both fictional sites (the four named in ADR 0014's gate), and the automated precheck is green.
Facebook is expected to pass too; a Facebook-only failure is recorded and decided by the owner (it
is not in ADR 0014's list of must-haves). Fail: a must-have app shows no card, a wrong card or the
host's generic card. Record per app: pass or fail, the card's fields, the date, and the workaround
(for example an allow rule for the crawler, a smaller image).

### E5: LCP at most 2.5 s on Lighthouse Slow 4G

Why: no Azure call on the first-paint path; the budget must hold with injection and R2 reads in it.

Run:

1. Use the **real `apps/web` build** as the shell and a representative hero (a generated 1600 px
   image, responsive variants, about 150 KB served), not a stub page; add the site JSON for
   `anna-ben`.
2. Lighthouse CLI, mobile preset, default throttling (simulated Slow 4G, 4x CPU slowdown, see the
   [Lighthouse throttling docs](https://github.com/GoogleChrome/lighthouse/blob/main/docs/throttling.md)),
   performance category only, 5 runs, take the **median**; once more with
   `--throttling-method=devtools` as a second opinion; once warm and once after purging the
   cache entry of the page (cold edge cache).
3. Repeat from a second location if possible (a laptop on a different network, or a cloud VM in
   another region); also record the home page's LCP element and TTFB.

Pass: median LCP at most 2.5 s (simulated Slow 4G, warm and cold-edge); the `devtools` run is
informational unless it exceeds 3.5 s (proposed), in which case investigate before passing.
Fail: median above 2.5 s after the cheap fixes (preload of the hero, `fetchpriority`, image size,
cache headers). If it fails only because of work the Worker does per request, the ADR's next step
is server rendering inside the Worker, not Front Door: record that as "PASS with workaround
pending". Record: LCP, FCP, TTFB, transfer size, number of requests, vantage points.

### E6: publish to live and rollback through the R2 pointer

Why: ADR 0015 targets at most 5 s from Publish to live, and rollback is a pointer change. R2 is
strongly consistent and a read after a write sees the new object globally
([consistency](https://developers.cloudflare.com/r2/reference/consistency/)); the risk is our own
caching, and a **cache in front of a custom domain can serve an overwritten object until it
expires or is purged** (same page).

Run (`publish.ts`, `rollback.ts`, `poll-live.ts`):

1. Variant A, no caching: the Worker reads the pointer and the version on every request, and sets
   `Cache-Control: no-cache` on the HTML. Variant B, memo: the Worker keeps the pointer for 1 s in
   the isolate. Variant C, cached HTML (used in E7): the rendered HTML is stored with the Cache API
   keyed by `siteId` and **version**, so a pointer change is a different key.
2. For each variant, 20 rounds: write `versions/v<n>/site.json`, then flip `hosts/<hostname>`, take
   `t0` when the pointer `PUT` returns, then poll the live URL every 100 ms from the laptop **and**
   from a second vantage point until the page shows the new version. `t_live = t_first_new - t0`.
3. Rollback: flip the pointer back to `v<n-1>`; same polling, 20 rounds.
4. Include the case of a second Worker data centre: poll from a VPN or cloud VM in another region.
5. Writes use the S3 API with the EU endpoint and token `r2-objects`; a Worker binding write is
   also acceptable (record which the real API will need).

Pass: publish-to-live p95 at most 5 s **and** the maximum at most 5 s over the 20 rounds, same for
rollback, on both vantage points, for at least one variant that satisfies E7 and E5. Fail: any round
above 5 s for every variant. Record: p50, p95, max per variant and vantage point.

### E7: cache purge by tag for Worker responses

Why: deletion and takedown purge by URL, prefix or cache tag ([ADR 0015](../adr/0015-runtime-publishing-replaces-the-bake.md)).

Facts: purge by tag, prefix and hostname is available on **all plans** since April 2025, with
plan-dependent rate limits ([changelog](https://developers.cloudflare.com/changelog/post/2025-04-01-purge-for-all/));
the `Cache-Tag` header is at most 16 KB, up to 100 tags per purge call
([purge by tag](https://developers.cloudflare.com/cache/how-to/purge-cache/purge-by-tags/)); the
Workers Cache API's `cache.put()` respects `Cache-Tag`, `cache.match()` does not return it, the
cache is **per data centre** and `cache.delete` only affects the current data centre
([Cache API](https://developers.cloudflare.com/workers/runtime-apis/cache/)). Whether a **tag
purge reaches entries stored by `cache.put()` in every data centre** is the open question
**(verify)**; the docs do not state the plan limits of the purge rate for the Free plan, read the
[purge page](https://developers.cloudflare.com/cache/how-to/purge-cache/).

Run:

1. Variant C from E6: after rendering, `cache.put()` the HTML with `Cache-Tag: site-anna-ben`
   (and `site-clara-david` for the other site) and `Cache-Control: public, max-age=3600`; the
   response a guest gets must not expose internal tags (**verify** that `Cache-Tag` is not visible
   to the client).
2. Warm the cache from at least two data centres (laptop plus a VPN or cloud VM; the `cf-ray`
   suffix names the data centre, record only that, not the full ray id), and confirm hits with a
   response header the Worker sets (`x-edge-cache: HIT|MISS`).
3. Purge with the `purge` token: `POST /zones/<zone-id>/purge_cache` with `{"tags":["site-anna-ben"]}`
   ([purge API](https://developers.cloudflare.com/api/resources/cache/methods/purge/)). Poll until
   the next request is a MISS.
4. Assert that `clara-david` stays a HIT (tags are independent), and that the purge of a
   not-cached tag succeeds.
5. Negative control: change the page content in R2 **without** purge and show the stale copy is
   served until `max-age`, to prove the test can fail.

Pass: after the purge, the next request is a MISS at every tested data centre within 30 s (proposed;
the docs advertise a much faster purge **(verify)**), the other site is untouched. Fail: tagged
`cache.put()` entries survive a tag purge in any tested data centre. Workaround to try first: serve
the Worker response through a subrequest `fetch` to an internal cache-friendly URL so the CDN cache,
not the Cache API, holds it **(verify that this suits Workers on a route)**. Because normal
operation needs **no** purge (versioned keys, E6 variant C), a fail here is "PASS with workaround"
if a purge by URL or by prefix works; it becomes blocking only if takedown cannot be enforced within
30 s by any method. Record: purge latency per data centre, the method that worked.

### E8: the signed HMAC proxy to a Flex function

Why: the Function App's default host stays publicly reachable, so the signature is checked in
middleware before any function; `/api/health` is the only unsigned route
([ADR 0014](../adr/0014-one-central-platform-with-cloudflare-edge.md), risky path: the real build is
reviewed independently, the spike only has to prove feasibility).

Run:

1. Deploy `spike/api` to a throwaway Flex app in `germanywestcentral` (managed identity to a storage
   account with a `Nonces` table; no connection string).
2. Context sent by the Worker: headers `X-Edge-Context` (base64url JSON with `siteId`, host, guest
   address from `CF-Connecting-IP`, nonce, timestamp, `kid`) and `X-Edge-Signature`
   (HMAC-SHA256, base64url) over this **canonical string**, joined by newlines:
   `v1`, method, path, query (sorted), `siteId`, host, client address, nonce, timestamp,
   `sha256(body)` as hex. The Worker signs with WebCrypto
   ([Web Crypto](https://developers.cloudflare.com/workers/runtime-apis/web-crypto/)); the middleware
   compares in constant time (`CryptographicOperations.FixedTimeEquals`). The Worker **removes**
   any client-sent `X-Edge-*` headers before signing. TypeScript and .NET both read
   `fixtures/hmac-vectors.json` so the canonical string cannot drift.
3. Tests (each an automated case, run from the laptop against the Worker and against the Function
   App's own default host):
   - valid signed `GET` and `POST` with body: 200
   - each field tampered one at a time (method, path, query, siteId, host, address, nonce,
     timestamp, body): 403
   - timestamp 61 s old or in the future: 403; 59 s: 200
   - the **same nonce twice**: second request 403, also when the second request is routed to a
     different instance (scale out by sending 20 parallel requests with `maxInstanceCount` above 1,
     or with two always-ready instances); proves the nonce store must be Table Storage, not memory
   - unknown `kid` or a key not in the accepted pair: 403; **rotation**: with keys A and B accepted,
     sign with B, then remove A, then sign with A: 403
   - client-supplied `X-Edge-*` headers sent to the Worker are replaced, not forwarded
   - `GET /api/health` **without** signature: 200, and it does no storage I/O
   - **direct access refused**: every route except `/api/health` on the Function App's default host,
     with no signature or a forged one: 403 and no function body ran (check the invocation count in
     the portal or Application Insights, it must not grow)
   - 403 bodies are identical for every failure cause (no oracle)
4. Latency: Worker to function, 100 signed requests warm from 2 vantage points; p50 and p95
   against calling the function directly; the nonce insert adds a Table Storage round trip,
   record its p95.
5. Optional defence in depth **(verify)**: restrict the Function App's inbound access to Cloudflare's
   published IP ranges; record whether Flex supports it and what it costs, not required to pass.

Pass: every test above gives the stated status; direct access is refused; replay is refused across
instances; signed proxy overhead p95 at most 50 ms warm over a direct call (proposed, the network
leg is mostly fixed); `/api/health` unsigned. Fail: any tamper, replay or direct-access case
returns 2xx. Record: the table of cases with status codes, latencies, and the nonce store's p95.

### E9: cold start of the Flex function after 30 minutes idle

Why: Flex Consumption scales to zero, so the first API call after idle waits for a cold start; guest
pages are unaffected. One always-ready instance (512 MB, about EUR 5.90 a month per ADR 0014)
removes it ([Flex Consumption](https://learn.microsoft.com/azure/azure-functions/flex-consumption-plan)).
The owner's threshold is **about 2 s**.

Run (`cold-probe.ts`, started on day 0 evening because every sample needs 30+ idle minutes):

1. Representative function: not just `/health`, but a signed route that validates the signature,
   inserts a nonce and reads one Table Storage row through the managed identity (what the first RSVP
   or sign-in call will do).
2. Series A, **always-ready 0**, instance memory 512 MB: wait 35 minutes with no traffic, send one
   signed request **through the Worker** and record time to first byte; repeat at least 8 times,
   spread over day and night (the probe sleeps between samples and records only numbers). Do the
   same for the unsigned `/api/health` as a second column.
3. Series B, **always-ready 1** for the `http` group: `az functionapp scale config always-ready set
   --settings http=1`, memory 512 MB ([how-to](https://learn.microsoft.com/azure/azure-functions/flex-consumption-how-to));
   same probe, 8 samples, plus 20 warm samples.
4. Variant, **keep-warm ping**: send `GET /api/health` 10 s before the signed request (simulating
   the page's keep-warm call before the RSVP form is used); records whether the ping hides the cold
   start.
5. Optionally series C with instance memory 2048 MB (the default size) for comparison.

Decision (not a go/no-go for the edge): cold TTFB median at most 2 s **and** worst of 8 at most
3 s (proposed) in series A means no always-ready instance; otherwise the production plan includes
one, and E12 adds the cost. If series B is also above 2 s, record that (it points at app start-up
work, not at Flex). Record: min, median, p95, max for A, B and the ping variant, the sample count,
and the hours of the day.

### E10: zero third-party requests and no cookies on guest pages

Why: privacy wording is "no trackers, no third-party requests"; the edge must not add any
([ADR 0014](../adr/0014-one-central-platform-with-cloudflare-edge.md)). Cloudflare may set cookies
for bot or challenge features ([Cloudflare cookies](https://developers.cloudflare.com/fundamentals/reference/policies-compliances/cloudflare-cookies/)).

Run `spike/guards/no-third-party.spec.ts` (Playwright, Chromium and WebKit, both fictional hosts,
mobile viewport):

1. Load the page, scroll to the end (the RSVP section nears the viewport), wait for network idle.
2. Assert every request URL has the site's own origin (a request-level allow list of exactly that
   origin; the `<sites-domain>` shell and `/media/` only), no request to any other host, **including
   `cdnjs`, `cloudflareinsights.com` or `challenges.cloudflare.com`**; and no WebSocket.
3. Assert no response sets `Set-Cookie`, `context.cookies()` is empty, `document.cookie` is empty,
   `localStorage` and `sessionStorage` are empty after the load.
4. Assert the response headers carry the security headers the shell sets (CSP without
   `unsafe-inline` for scripts, `Referrer-Policy`, `X-Content-Type-Options`) and that the HTML
   contains no script the shell did not ship (catches injected beacons and email-obfuscation
   scripts).
5. **Negative control:** turn one risky zone setting on (for example Rocket Loader or Web Analytics
   auto-install, see E11), reload the test, and show the guard **fails**; then turn it off.
6. Also run it against `/api/health` through the Worker (same assertions on headers and cookies).

Pass: all assertions hold for both hosts and both browsers, and the negative control fails as
expected. Fail: any third-party request or cookie. Record: request count per page, allowed origins,
the negative control's result.

### E11: Cloudflare zone settings that must be off

Why: features that can add scripts, cookies or third-party requests must stay off, set by a
bootstrap script and proven by a drift check
([ADR 0014](../adr/0014-one-central-platform-with-cloudflare-edge.md)). The spike builds the
read-only check against `<sites-domain>` and records what the dashboard defaults are.

| Setting                                                     | Required       | Why                                                                                                            | Docs                                                                                         |
| ----------------------------------------------------------- | -------------- | -------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- |
| Email Address Obfuscation                                   | off            | rewrites HTML and adds a script                                                                                | [docs](https://developers.cloudflare.com/waf/tools/scrape-shield/email-address-obfuscation/) |
| Rocket Loader                                               | off            | rewrites script tags and loads its own script                                                                  | [docs](https://developers.cloudflare.com/speed/optimization/content/rocket-loader/)          |
| Always Online                                               | off            | crawls the site and stores copies at a third party **(verify)**                                                | [docs](https://developers.cloudflare.com/cache/how-to/always-online/)                        |
| Speed Brain                                                 | off            | adds speculation rules to HTML responses                                                                       | [docs](https://developers.cloudflare.com/speed/optimization/content/speed-brain/)            |
| Bot Fight Mode                                              | off            | can challenge crawlers (link cards break) and sets cookies                                                     | [docs](https://developers.cloudflare.com/bots/get-started/bot-fight-mode/)                   |
| Web Analytics (automatic setup)                             | off            | injects a beacon calling a Cloudflare host                                                                     | [docs](https://developers.cloudflare.com/web-analytics/)                                     |
| Zaraz                                                       | off            | third-party tool manager                                                                                       | [docs](https://developers.cloudflare.com/zaraz/)                                             |
| Browser Integrity Check, Security Level, Hotlink Protection | review, decide | can block the link-preview crawlers or image fetches (E4); keep the lowest setting that passes E4 **(verify)** | zone settings                                                                                |
| Crawler Hints, AI crawler and managed `robots.txt` features | review         | change robots or share URLs with search engines **(verify)**                                                   | dashboard                                                                                    |

Run:

1. Record the account's **defaults** on a new zone for each row (a fresh zone may have some on).
2. Write `zone-settings-check` (read-only, `settings-read` token): fetch the zone settings through
   the API ([zone settings](https://developers.cloudflare.com/api/resources/zones/subresources/settings/);
   setting ids such as `email_obfuscation`, `rocket_loader`, `always_online` and `speed_brain`
   **(verify the ids with `GET /zones/<zone-id>/settings`)**; bot and analytics settings have their
   own endpoints **(verify)**) and exit non-zero when a required-off setting is on or a row cannot
   be read (an unreadable setting counts as a failure).
3. A setter script (`bootstrap` in the real build) turns each setting off through the API; run it
   twice to show it is idempotent.
4. Flip one setting on by hand and show the drift check fails, then the Playwright guard (E10)
   also fails.

Pass: every required-off row is off, set by a script, the drift check is read-only and detects a
flip, and the guard from E10 agrees. Fail: a row cannot be turned off on the Free or Workers Paid
plan, or cannot be read by the API (then the drift check needs a different mechanism: record it).
Record: the list of defaults, the setting ids and endpoints that worked.

### E12: cost projection against about EUR 17 a month

Why: hosting at most about EUR 17 a month is part of the gate. Almost everything fixed is known;
the variable part must be shown to be small.

Prices read on 2026-12-01 (re-check at the time of the decision): Workers Paid from $5 a month with
10 million requests and 30 million CPU ms included, **static asset requests free and unlimited**,
subrequests not billed ([Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/));
R2 Standard $0.015 per GB-month, $4.50 per million Class A and $0.36 per million Class B operations,
free tier of 10 GB, 1 million Class A and 10 million Class B operations a month, **egress free**
([R2 pricing](https://developers.cloudflare.com/r2/pricing/)). Flex Consumption bills on-demand
execution, memory and always-ready baseline ([Flex billing](https://learn.microsoft.com/azure/azure-functions/flex-consumption-plan));
the free grant and the always-ready price are to be read there **(verify)**; ADR 0014 assumes about
EUR 5.90 for one 512 MB always-ready instance.

Run: fill the table from the **measured** numbers (E3 CPU, E8 request mix, E9 decision) for a
stated scenario. Proposed scenario (the owner may change it): 20 live sites, 3,000 page views per
site and month (60,000), each view = 1 Worker invocation for HTML, about 25 further requests that
are static assets or media (if `run_worker_first` routes **all** requests through the Worker these
count as Worker requests, so count them), 2 R2 reads per HTML request, 5 % of views calling `/api`,
20 publishes per site and month, 50 GB of media. Also compute a **10x stress** scenario and a
**viral** scenario (one site with 1 million views) to show the cost does not jump.

| Line                                                       | Formula or source                                  | EUR per month |
| ---------------------------------------------------------- | -------------------------------------------------- | ------------- |
| Workers Paid base                                          | $5, converted at the day's rate                    |               |
| Workers requests above 10 million, CPU above 30 million ms | scenario x measured CPU                            |               |
| R2 storage (above 10 GB)                                   | GB x $0.015                                        |               |
| R2 Class A / Class B operations above the free tier        | scenario                                           |               |
| Flex on-demand executions and memory                       | scenario x measured duration, minus the free grant |               |
| Flex always-ready instance (only if E9 says so)            | about 5.90 (ADR 0014), re-check                    |               |
| Table and Blob storage, transactions                       | scenario                                           |               |
| Key Vault operations                                       | secrets read per cold start                        |               |
| Application Insights and Log Analytics (daily cap)         | the existing cap                                   |               |
| Domains (sites domain and app domain, per month)           | yearly price / 12                                  |               |
| **Total**                                                  |                                                    |               |

Pass: total for the proposed scenario at most about EUR 17, and the 10x and viral scenarios stay
within the budget alert's reaction ([cost and abuse](../cost-and-abuse.md)). Between EUR 17 and
20: the owner decides. Above EUR 20, or a cost with no ceiling (no cap against a flood), fail.
Record: the filled table, the scenario, and which line moves the total most.

## ADR 0014 result table

Copy into ADR 0014 (Consequences, replacing the spike gate paragraph) when the spike is done. The
"gate" column repeats what ADR 0014 lists; "threshold" is this runbook's; "verdict" is PASS, FAIL or
PASS with workaround.

| #   | Gate (ADR 0014)                         | Threshold                                                                      | Measured | Verdict | Notes |
| --- | --------------------------------------- | ------------------------------------------------------------------------------ | -------- | ------- | ----- |
| E0  | tested locally                          | `wrangler dev` and Vitest run locally; shell fits Static Assets limits         |          |         |       |
| E1  | wildcard TLS                            | valid cert on 3 hosts, no per-host record or manual step                       |          |         |       |
| E2  | routing by host                         | all cases correct, no leakage, pointer reads p95 at most 100 ms (proposed)     |          |         |       |
| E3  | (ADR 0015) injection is safe            | every hostile payload inert; CPU p99 at most 10 ms (proposed)                  |          |         |       |
| E4  | link cards                              | WhatsApp, iMessage, Signal, Telegram correct for 2 sites; Facebook expected    |          |         |       |
| E5  | LCP at most 2.5 s on Slow 4G            | median of 5, simulated Slow 4G, warm and cold edge                             |          |         |       |
| E6  | publish to live at most 5 s             | p95 and max at most 5 s, publish and rollback, 2 vantage points                |          |         |       |
| E7  | cache purge by tag for Worker responses | MISS at every tested data centre within 30 s (proposed), other site untouched  |          |         |       |
| E8  | signed proxy to Flex (risky path)       | all cases as listed, direct access refused, replay refused across instances    |          |         |       |
| E9  | cold start measured                     | median at most about 2 s, worst of 8 at most 3 s (proposed), else always-ready |          |         |       |
| E10 | zero third-party requests, no cookies   | Playwright guard green, negative control red                                   |          |         |       |
| E11 | zone features off                       | all required-off settings off, script-set, drift check detects a flip          |          |         |       |
| E12 | hosting at most about EUR 17 a month    | proposed scenario total at most about EUR 17                                   |          |         |       |

Decision: GO Cloudflare | GO Cloudflare with always-ready instance | NO-GO, Front Door |
NO-GO, other. Date, by whom, spike commit.

## Decision rule

**Go (Cloudflare edge)** when **all** of these hold:

- E1, E2, E3, E4 (four apps), E5, E6, E7, E8, E10 and E11 are PASS or PASS with workaround, where a
  workaround costs nothing extra and needs no manual step in normal operation;
- E12 is at most about EUR 17 (the owner may accept up to EUR 20);
- E9 is recorded; it decides always-ready yes or no and does not block.

**Go with always-ready** when E9 series A misses the 2 s threshold and E12 including the always-ready
line is still within the budget.

**No-go, switch to Azure Front Door with Blob pages** when a must-have fails **and** no workaround
within the one-hour limit rescues it, in particular:

- E1: no valid wildcard certificate on `*.<sites-domain>` without per-host steps;
- E3: injection cannot be made safe (a payload still executes), or E6 cannot reach 5 s in any
  variant;
- E4: a must-have app does not show a correct card and no setting or rule fixes it;
- E7: takedown cannot be enforced within 30 s by any method;
- E8: replay or direct access cannot be refused;
- E10 or E11: a script, cookie or third-party request cannot be removed;
- E12: the budget is exceeded with no cap.

Before the owner confirms the fallback, spend **half a day** (inside the 3 days, or as day 4) on
three Front Door checks, because the fallback is not a guaranteed pass: a wildcard custom domain
with a managed certificate and the manual DNS revalidation ADR 0014 describes; publish-to-live and
purge time through Front Door and Blob pages, where **Front Door purge can take minutes**
**(verify)**, so the owner decides whether the 5 s target is relaxed; and the fixed cost (about
EUR 31 a month per ADR 0014, re-check) against the budget. With Front Door the HTML is prerendered
per site at publish (there is no HTMLRewriter), which is the alternative ADR 0015 lists; API, data
model and renderer stay identical.

**Other outcomes:** if the only blocker is the EU-only processing wish for beta couples, ADR 0014's
exit is one Azure web server in Germany with a wildcard certificate and no CDN; that is a separate
decision, not this spike's. A failed spike is a valid result: record it, update ADR 0014 (Status
stays Accepted for the platform, the edge paragraph changes), and open the follow-up issues.

## Clean-up

1. Owner revokes all four API tokens, removes the throwaway zone or its Worker routes and wildcard
   DNS record, and deletes the Worker, both R2 buckets (they contain only fictional data) and the
   `rg-edge-spike` resource group.
2. Delete the `chore-edge-spike` branch (local and remote) after `RESULTS.md` content is copied into
   the ADR 0014 update and the tracker issue; keep nothing from the branch on `main` except through
   a new, reviewed issue and PR.
3. Check that no real hostname, id or token reached the repo, an issue or a CI log (`git log -p`
   search on the branch before deleting it).

## Sources

Cloudflare (read 2026-12-01):

- [Universal SSL](https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/) and
  [its limitations](https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/limitations/):
  apex and first-level subdomains on a full setup.
- [Wildcard DNS records](https://developers.cloudflare.com/dns/manage-dns-records/reference/wildcard-dns-records/):
  can be proxied on all plans; an explicit record wins.
- [Workers routes](https://developers.cloudflare.com/workers/configuration/routing/routes/) and
  [Custom Domains](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/):
  `*.` route patterns match subdomains; Custom Domains do not support wildcards.
- [Static Assets](https://developers.cloudflare.com/workers/static-assets/) and
  [limits](https://developers.cloudflare.com/workers/static-assets/billing-and-limitations/).
- [R2 data location](https://developers.cloudflare.com/r2/reference/data-location/) (jurisdiction fixed at
  creation, `jurisdiction` in the binding, EU S3 endpoint) and
  [R2 consistency](https://developers.cloudflare.com/r2/reference/consistency/).
- [HTMLRewriter](https://developers.cloudflare.com/workers/runtime-apis/html-rewriter/),
  [Cache API](https://developers.cloudflare.com/workers/runtime-apis/cache/),
  [purge by tag](https://developers.cloudflare.com/cache/how-to/purge-cache/purge-by-tags/),
  [purge for all plans](https://developers.cloudflare.com/changelog/post/2025-04-01-purge-for-all/).
- [Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/),
  [R2 pricing](https://developers.cloudflare.com/r2/pricing/),
  [Workers limits](https://developers.cloudflare.com/workers/platform/limits/).
- [Cloudflare cookies](https://developers.cloudflare.com/fundamentals/reference/policies-compliances/cloudflare-cookies/).

Azure: [Flex Consumption plan](https://learn.microsoft.com/azure/azure-functions/flex-consumption-plan)
(always ready, billing), [Flex how-to](https://learn.microsoft.com/azure/azure-functions/flex-consumption-how-to)
(regions, instance memory, always-ready commands).

Open items marked **(verify)** in this file are listed as questions in the spike's tracker issue so
that none is forgotten.

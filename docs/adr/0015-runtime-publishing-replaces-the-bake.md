# ADR 0015: Runtime publishing replaces the bake at deploy

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** product owner
- **Supersedes:** [ADR 0003](0003-private-instance-repo-baked-at-build.md)

## Context

ADR 0003 baked each couple's content into a static build from a private instance repo. With many
self-service couples that means a deploy per edit (about 13 minutes today, of which the build is
about 1 s). Competitors show edits within seconds. Link previews (WhatsApp, iMessage, Telegram,
Facebook) read only the first HTML response and run no JavaScript, so per-couple title, description
and preview image must be in the HTML itself.

## Decision

- A couple's site is a **versioned JSON document** (the "site document"): `schemaVersion`,
  languages with a default, a design preset with limited overrides, ordered blocks with ids, image
  references `{assetId, focal}`. Strict when writing, tolerant when reading; pure upgrade functions.
  Operational settings (RSVP open, deadline, cap, pause, plan) are **not** in the document
  ([ADR 0017](0017-passes-and-site-settings-are-runtime-data.md)).
- **Draft:** one blob per site, saved with `If-Match`, at most 256 KB. **Live preview:** the real
  renderer in a sandboxed iframe receives the draft through `postMessage`; no network round trip.
- **Publish:** the API freezes the draft; a jobs step validates it with the existing Zod schemas and
  `checkSiteContent`, projects head tags, theme and CSP data per language, writes an immutable
  `versions/<v>/site.json` to R2 and then flips the host pointer object (`hosts/<hostname>` in R2). Target at most 5 s. Rollback and
  pause are pointer changes. No purge in normal operation; deletion and takedown purge by URL, prefix or cache tag.
- **Delivery** is edge injection ([ADR 0014](0014-one-central-platform-with-cloudflare-edge.md)):
  one shared shell build for every couple, the site document inline as `application/json`. Head
  values are set through HTMLRewriter's escaping text and attribute APIs; the inline JSON escapes
  `<`, `>`, `&`, U+2028 and U+2029 so `</script>` cannot close the block; the CSP allows no inline
  script. Couple-controlled text on a shared host is otherwise stored XSS. Server
  rendering is added inside the Worker only if the Lighthouse gate fails.
- No data lake: a document is 20-100 KB; R2 and Table/Blob are enough.
- The shell and the document are separate versions; each shell build's hashed assets are also
  copied to R2 and kept at least 13 months, because Static Assets keep only the current
  deployment's files and older published versions must keep rendering.
- The private instance repos, `instance.json`, the bake CLI and the CI bake are retired after the
  skeleton passes; the sample instance becomes the demo sites.

## Consequences

- Instant preview, publish in seconds, rollback in a second, immutable history per site.
- Breaking schema changes are cheapest before the editor stores couples' documents, so document v2
  lands first.
- Release flags per environment (ADR 0005) no longer travel in `build.json` for couple content.

## Alternatives considered

- **Client-side fetch of the document only:** generic link previews.
- **Prerender HTML per site at publish:** every rename, alias or renderer release re-renders all.
- **Next.js per-request rendering:** framework migration, cold starts.
- **Live on every save:** half-finished edits reach guests; publish is the safer default.

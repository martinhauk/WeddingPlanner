# ADR 0017: Passes, site lifecycle and site settings are runtime data

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** product owner
- **Amends:** [ADR 0005](0005-feature-flags-per-environment.md), [ADR 0002](0002-azure-table-storage.md)

## Context

ADR 0005 keeps feature flags per environment in `instance.json`, baked at build. With many couples,
what a site may do (RSVP open, deadline, cap, languages, photos, own domain) differs per site and
changes without a deploy. Paid passes through an external merchant of record come last, but nothing
built now may block them.

## Decision

Three layers:

1. **Release flags** stay per environment (platform config), for unfinished features.
2. **Entitlements:** a site holds `Grant` rows (`Entitlements` table, PartitionKey = `siteId`) with
   source (beta, manual, purchase, coupon), validity from/to and capability keys. A pure
   `EntitlementCalculator.Compute(grants, now)` in `WeddingPlanner.Domain` yields the current
   capabilities and limits. **Features check entitlements, never a payment provider.**
3. **Site settings** (RSVP open, deadline, time zone, cap, pause) are data on the `Sites` row; each
   limit is `min(entitlement limit, platform ceiling)`.

Site lifecycle: draft (free to build and preview) → published (needs an active pass) → paused →
expired → deleted. Defaults (changeable, owner 2026-11-30):

- **Beta pass:** no end date until the owner decides otherwise.
- **Grace period** after a pass ends: 14 days (guests still see the site, couple read-only).
- **Expired site** is kept 90 days, then deleted.
- **Guest data** (RSVPs, guest lists) is deleted 12 months after the wedding date unless the pass
  is extended.

Payments, later: a hosted checkout of a merchant of record (Paddle is a candidate), our `siteId` and
`accountId` as metadata, signature-verified webhooks, idempotency by a claim table of event ids, one
`SyncOrder` that reads the order back; the provider's customer is keyed by `accountId`. Nothing
joins on email. Purge jobs for expiry and retention are built later; the dates are stored now.

## Consequences

- Per-deployment RSVP settings and the 300-reply cap move to per-site data.
- Pricing models (one-time pass, add-ons) fit the same grant model. A merchant of record changes
  who the seller is, which the legal texts must reflect.
- `docs/privacy/data-inventory.md` and the privacy notice change in the PR that implements this
  (today they promise deletion in the third month after the wedding). The purge job ships before
  the first real couple's earliest deletion date; during the private beta the stricter of the two
  dates applies.

## Alternatives considered

- **Plan field on the site:** no history, no stacking of grants.
- **Check the payment provider at runtime:** couples features to one vendor.

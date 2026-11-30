# ADR 0018: Private beta on test, public beta on production

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** product owner
- **Amends:** [ADR 0012](0012-production-off-until-first-customer.md), [ADR 0004](0004-environments-e2e-test-production.md)

## Context

ADR 0012 switched production off until the first customer. With the platform model of
[ADR 0014](0014-one-central-platform-with-cloudflare-edge.md) there is a phase before customers pay
in which friendly couples build real sites.

## Decision

- **Private beta runs on test,** the place for early couples. This replaces ADR 0012's sentence
  that test holds no real person's data. Once real couples exist there: no destructive resets,
  schema changes need an upgrade path, and the unapproved auto-deploy of every merge to test
  (ADR 0004) stays only while that is acceptable to the owner.
- **Public beta runs on production.** `PRODUCTION_ENABLED` stays the switch and is turned on by
  the owner when the public beta opens. Real guest data should live on production by then.
- e2e keeps the write-path tests; test and production stay read-only for deployed smoke tests.

## Consequences

- Addresses move from the test sites domain to the real one at the switch; Microsoft identities are
  re-keyed once by `oid` at the first production sign-in
  ([ADR 0016](0016-couples-sign-in-with-our-own-openid-connect-client.md)); backups, privacy notice
  and processing terms apply on test as soon as real people sign up.
- Production stays off (no cost) until the public beta.
- Legal texts, business registration and payments are prepared as pages and design only, with no
  spending until the owner decides (2026-11-30).

## Alternatives considered

- **Private beta on production:** turns on production cost and approvals before anyone pays.
- **A fourth beta environment:** another stack to run for no gain.

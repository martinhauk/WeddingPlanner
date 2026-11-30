# ADR 0016: Couples sign in through our own OpenID Connect client

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** product owner
- **Supersedes:** [ADR 0001](0001-hosting-azure-static-web-apps.md) for admin sign-in

## Context

Self-service couples (two partners plus helpers) need accounts. Static Web Apps invitations cap at
25 users, offer Microsoft accounts only and give no roles per couple. The owner wants no lock-in to
one vendor, personal Microsoft accounts as the minimum, and more providers added later without
migrating users. Findings of 2026-11-28:

- Microsoft Entra External ID could do it, but users and passwords would live in Microsoft's
  directory (the lock-in to avoid). Login brokers still need our own app registrations at Microsoft,
  Google and Apple, and the user directory and identifiers live at the vendor, the real lock-in.
- Personal Microsoft accounts: app registration "personal accounts only", authority `consumers`;
  `sub` differs per app registration, `oid` does not; the email claim is not trustworthy.
- Google: stable public `sub`. Apple needs a paid developer membership and a primary App ID; Apple's
  guide and a support engineer also say an App Store app is required. Whether an unpublished App ID
  suffices is unresolved, so Apple is dropped for now and checked with Apple before any work.
- The ASP.NET Core remote-authentication handlers do not run inside the Functions isolated worker.

## Decision

- Sign-in is a **backend-for-frontend in the API**: a hand-written authorization code flow with
  PKCE, `state` and `nonce`, using `Microsoft.IdentityModel.Protocols.OpenIdConnect` and
  `Microsoft.IdentityModel.JsonWebTokens`. No tokens of the provider are stored.
- **Our accounts, no broker.** Tables: Accounts, IdentityIndex (key: hash of issuer + subject,
  insert-only = uniqueness), Sessions, AuthTransactions, Memberships. Never link accounts by email;
  the contact email is separate and verified by us. For Microsoft request the `profile` scope and
  store `oid` too, so identities can be re-keyed when the app registration changes; the account and
  identity rows are copied from test to production at the switch.
- **Session:** own `__Host-sid` cookie (HttpOnly, Secure, SameSite=Lax), 30 days absolute, 7 days
  idle, revocable; stored hashed and replaced at every sign-in. Lax because Strict is not sent on
  the navigation after the callback redirect or from email links; state-changing API routes therefore
  require an exact Origin check plus a custom header. Sign-in transaction cookie `__Host-atx` is
  SameSite=Lax (the provider returns by a cross-site GET), None only if a provider needs
  `form_post`.
- **Providers by configuration:** a provider registry with one feature flag per provider and a
  small adapter each. Order: Microsoft (consumers), then Google, then email one-time code, then
  passkeys (`Fido2` library); passwords only if couples ask.
- Replaces `Security/AdminAuthorizationMiddleware.cs` (trusts the SWA principal header). The login
  code is a risky path: independent review, and a penetration test before the paid launch.
- Sign-up is open in the beta (owner, 2026-11-30); abuse limits and invites come later.

## Consequences

- No monthly cost for login. Effort: core flow 6-9 days, Microsoft 0.5 day, Google 0.5-1 day.
- We own account recovery and the security of the flow (a reviewed, tested code path).

## Alternatives considered

- **Entra External ID:** Microsoft lock-in. **Auth0, Clerk, ZITADEL, Logto, WorkOS, Kinde:** still
  need our app registrations, and the user directory and identifiers live at the vendor. **Keycloak self-hosted:** operations.

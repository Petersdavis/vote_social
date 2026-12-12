# Vote Social — Application API Specification

This document is the authoritative **API layer** definition for the Vote Social
backend. It translates every feature in [`../FEATURES.md`](../FEATURES.md) into
concrete HTTP endpoints, methods, request/response data structures, and
authorization rules.

It is derived directly from the USER-perspective feature list: each feature
section in `FEATURES.md` maps to one API section here, and the traceability
table at the end of this document proves the mapping is complete in both
directions. The API is implemented with **Axum** over a **single unified
PostgreSQL schema** (with the `pgvector` extension) — there is no second
database and no separate vector store.

## Conventions used in this document

- **Base path** — every endpoint is served under `/api/v1`. Paths below are
  written relative to that prefix unless stated otherwise.
- **Content type** — requests and responses are `application/json; charset=utf-8`
  unless an endpoint explicitly streams a file.
- **Authentication** — protected endpoints require a bearer access token:
  `Authorization: Bearer <access_token>`. Endpoints marked **public** require no
  token. Endpoints marked **admin** require a `PLATFORM ADMIN` role claim.
- **Actors** — `USER`, `VOTER`, `CANDIDATE` (a user who administers a
  `CANDIDATE_PROFILE`), `ORG ADMIN` (a user who administers a
  `VOTING_ORGANIZATION`), `JOURNALIST`, `PLATFORM ADMIN`. Authorization is
  enforced server-side on every write; the actor column below names the minimum
  role required.
- **Identifiers** — resource ids are UUIDv4 strings unless noted (e.g. `slug`,
  `boundary_url`). Timestamps are RFC 3339 UTC strings.
- **Pagination** — every collection endpoint accepts `?limit=` (default 20, max
  100) and `?cursor=` (opaque, stable sort key) and returns a
  `Paginated<T>` envelope (see [§22](#22-platform-wide-non-functional-requirements)).
- **Errors** — every error response uses the `ErrorResponse` shape (see
  [§22](#22-platform-wide-non-functional-requirements)) with an HTTP status and
  a stable machine-readable `code`.
- **Idempotency** — `PUT` and `DELETE` are idempotent; `POST` creates a new
  resource unless the endpoint documents upsert semantics.

## Endpoint index

| # | Section | Base path(s) |
| --- | --- | --- |
| 1 | Identity, Account & Session | `/auth`, `/me/security` |
| 2 | Personal Profile | `/me/profile`, `/users` |
| 3 | Trust, Verification & Role Promotion | `/me/verification`, `/claims`, `/admin/promotions` |
| 3a | Waitlist & Early Access | `/waitlist`, `/admin/waitlist` |
| 4 | Civic Geography & Boundary Resolution | `/postal-zones`, `/boundaries`, `/polling` |
| 5 | Elections, Races & Calendar | `/elections`, `/races`, `/calendar` |
| 6 | Candidates & Candidate Profiles | `/candidates` |
| 7 | Voting Organizations / Voting Blocks | `/organizations` |
| 8 | Issues (Global Scope) | `/issues` |
| 9 | Policies (Jurisdiction-Scoped) | `/policies` |
| 10 | Posts, Threads & Forum | `/posts` |
| 11 | Pledges (Voter & Organization) | `/pledges` |
| 12 | Lawn Signs, Volunteering & Supporter Actions | `/lawn-signs`, `/volunteer-shifts` |
| 13 | Testimonials & Endorsements | `/testimonials` |
| 14 | Messaging & Direct Communication | `/messages` |
| 15 | Subscriptions & Notifications | `/subscriptions`, `/notifications` |
| 16 | Karma, Badges & Reputation | `/me/karma`, `/badges` |
| 17 | Files & Media | `/files` |
| 18 | Search, Discovery & Feeds | `/search`, `/feed` |
| 19 | Semantic Search & Embeddings (pgvector) | `/search/semantic` |
| 20 | Journalist & Press Tools | `/press`, `/public/widgets` |
| 21 | Administration, Moderation & Audit | `/admin` |
| 22 | Platform-Wide Non-Functional Requirements | `/health`, all endpoints |

---

## 1. Identity, Account & Session

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `POST` | `/auth/register` | public | Register with email + password. |
| `POST` | `/auth/login` | public | Sign in with email + password, returns tokens. |
| `POST` | `/auth/oauth/google` | public | Exchange a Google OAuth code for a session. |
| `POST` | `/auth/verify-email` | public | Consume a time-limited email verification token. |
| `POST` | `/auth/verify-email/resend` | public | Re-send the verification email. |
| `POST` | `/auth/password/forgot` | public | Request a password reset token. |
| `POST` | `/auth/password/reset` | public | Consume a reset token and set a new password. |
| `POST` | `/auth/refresh` | USER | Exchange a refresh token for a new access token. |
| `POST` | `/auth/logout` | USER | Revoke the current session. |
| `GET` | `/me/security` | USER | Read own security settings (providers, sessions). |
| `PATCH` | `/me/security` | USER | Update password / linked providers. |
| `GET` | `/me/security/sessions` | USER | List active sessions. |
| `DELETE` | `/me/security/sessions/{session_id}` | USER | Revoke a specific session. |
| `DELETE` | `/me` | USER | Deactivate own account. |
| `POST` | `/admin/users/{user_id}/suspend` | admin | Suspend a user account. |
| `POST` | `/admin/users/{user_id}/reinstate` | admin | Reinstate a suspended account. |

**Data structures**

```jsonc
// RegisterRequest
{ "email": "voter@example.com", "password": "s3cret-min-12-chars" }

// RegisterResponse — 201 Created
// Registration does NOT sign the user in: the account must verify its email
// first, so the response reports the persisted account state, not a TokenPair.
{
  "user_id": "3f1c9a52-6a4e-4f0e-9a1e-2b7c8d9e0f11",
  "email": "voter@example.com", // normalised (trimmed + lower-cased)
  "email_verified": false,      // flips to true once /auth/verify-email succeeds
  "created_at": "2025-01-02T00:00:00Z"
}

// LoginRequest
{ "email": "voter@example.com", "password": "s3cret-min-12-chars" }

// OAuthGoogleRequest
{ "code": "4/0Ab...", "redirect_uri": "https://app.votesocial.ca/auth/callback" }

// TokenPair
{ "access_token": "eyJ...", "refresh_token": "rt_...", "expires_in": 3600, "token_type": "Bearer" }

// VerifyEmailRequest
{ "token": "evt_..." }

// VerifyEmailResponse — 200 OK
{
  "user_id": "3f1c9a52-6a4e-4f0e-9a1e-2b7c8d9e0f11",
  "email": "voter@example.com",
  "email_verified": true,
  "verified_at": "2025-01-02T00:05:00Z"
}

// ResendVerificationRequest
{ "email": "voter@example.com" }

// ResendVerificationResponse — 200 OK
// Deliberately uniform whether or not an unverified account exists, so the
// endpoint cannot be used to enumerate registered email addresses.
{ "sent": true }

// PasswordResetRequest
{ "token": "prt_...", "new_password": "n3w-s3cret-min-12" }

// SecuritySettings
{
  "email": "voter@example.com",
  "email_verified": true,
  "linked_providers": ["password", "google"],
  "active_sessions": [
    { "id": "uuid", "created_at": "2025-01-01T00:00:00Z", "last_seen_at": "2025-01-02T00:00:00Z", "user_agent": "..." }
  ]
}

// SuspendRequest
{ "reason": "spam" }
```

**Notes**

- Passwords are hashed server-side; the plaintext is never persisted or logged.
- A Google identity is linked to exactly one account; a second link attempt with
  the same provider subject returns `409 identity_already_linked`.
- Email verification and password-reset tokens are single-use and expiring;
  consuming one invalidates it.
- Every security-relevant event (signup, login, verification, password change,
  suspension) writes an `audit_log` row with actor, timestamp, and source
  metadata.
- `DELETE /me` deactivates the account and records the retention policy applied
  to authored content (retained, anonymized, or removed).

**Registration (`POST /auth/register`)**

- The email is normalised (trimmed and lower-cased) before it is persisted, so
  `Voter@Example.com` and `voter@example.com` are the same account. The
  `user_email_unique` constraint is the authority: a second registration for an
  existing address returns `409 email_already_registered`.
- The password is hashed with **Argon2id** and stored in
  `user_credential.password_hash`; the plaintext never reaches the database or
  the logs. The account row and its credential are written atomically.
- Validation runs at the API boundary and collects *all* field problems in one
  response (`422 validation_failed`, one entry per field in the error details):
  - `email` — `required`, `invalid_format` (exactly one `@`, dotted domain, no
    whitespace), `too_long` (> 254 chars).
  - `password` — `required`, `invalid_format` (all whitespace), `too_short`
    (< 12 chars), `too_long` (> 1024 chars).
- Registration issues a time-limited (24 h), single-use verification token,
  persists only its SHA-256 hash in `email_verification_token.token_hash`, and
  emails the plaintext token in a verification link. The plaintext token is
  never persisted.
- A `user.signup` row is appended to `audit_log` with the account as actor and
  target.

**Email verification (`POST /auth/verify-email`)**

- The token is looked up by hash; an unknown, already-consumed, or expired token
  returns `400 invalid_verification_token` (the three cases are deliberately
  indistinguishable to the client).
- On success the token is marked consumed (`consumed_at`) and the account's
  `email_verified_at` is set in the same operation, so a token can never be
  redeemed twice.
- Verifying an account that is already verified returns
  `409 email_already_verified`; a suspended or deactivated account returns
  `403 account_suspended` / `403 account_deactivated`.
- A `user.email_verified` row is appended to `audit_log`.

**Resend (`POST /auth/verify-email/resend`)**

- The response is always `200 { "sent": true }`, whether or not an unverified
  account exists, so the endpoint cannot be used to enumerate registered emails.
- Re-issuing invalidates every outstanding unconsumed token for the account, so
  only the newest link works. Verified, suspended, and deactivated accounts get
  no new token (but still receive the uniform response).
- A `user.email_verification_sent` row is appended to `audit_log` when a token
  is actually re-issued.

**Error codes for this section**

| Status | `error.code` | When |
| --- | --- | --- |
| `422` | `validation_failed` | A request field failed validation (see the error details). |
| `409` | `email_already_registered` | `POST /auth/register` for an existing email. |
| `400` | `invalid_verification_token` | Token unknown, consumed, or expired. |
| `409` | `email_already_verified` | Token valid but the account is already verified. |
| `403` | `account_suspended` | The account is suspended. |
| `403` | `account_deactivated` | The account is deactivated. |
| `500` | `internal_error` | Persistence or hashing failure. |

---

## 2. Personal Profile

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `POST` | `/me/profile` | USER | Create the personal profile (one-to-one with account). |
| `GET` | `/me/profile` | USER | Read own full profile including private fields. |
| `PATCH` | `/me/profile` | USER | Update editable profile fields. |
| `DELETE` | `/me/profile/attributes/{field}` | USER | Clear an optional attribute (distinct from "never set"). |
| `PUT` | `/me/profile/location` | USER | Set home location by postal code. |
| `PUT` | `/me/profile/roles` | USER | Declare role flags + supporting detail. |
| `PUT` | `/me/profile/visibility` | USER | Set profile/activity visibility preference. |
| `PUT` | `/me/profile/avatar` | USER | Upload/replace avatar (multipart). |
| `GET` | `/users/{user_id}` | USER | Read another user's public profile. |

**Data structures**

```jsonc
// ProfileCreateRequest
{ "first_name": "Ada", "last_name": "Lovelace", "display_name": "Ada L." }

// ProfileUpdateRequest (all fields optional)
{
  "first_name": "Ada",
  "last_name": "Lovelace",
  "display_name": "Ada L.",
  "bio": "Ward 6 resident.",
  "contact_preferences": { "email_opt_in": true }
}

// Profile (own view — includes private fields)
{
  "user_id": "uuid",
  "first_name": "Ada",
  "last_name": "Lovelace",
  "display_name": "Ada L.",
  "bio": "Ward 6 resident.",
  "avatar_url": "https://cdn.votesocial.ca/avatars/uuid.png",
  "postcode": "M5V 2T6",
  "city": "Toronto",
  "province": "ON",
  "roles": {
    "is_candidate": false,
    "candidate_election": null,
    "is_org_representative": false,
    "organization_name": null,
    "is_journalist": false,
    "published_article_url": null
  },
  "email": "voter@example.com",
  "email_verified": true,
  "verification_state": "verified",
  "profile_complete": true,
  "visibility": "public",
  "updated_at": "2025-01-02T00:00:00Z"
}

// PublicProfile (other-user view — public fields only)
{
  "user_id": "uuid",
  "display_name": "Ada L.",
  "bio": "Ward 6 resident.",
  "avatar_url": "https://cdn.votesocial.ca/avatars/uuid.png",
  "city": "Toronto",
  "province": "ON",
  "roles": { "is_candidate": false, "is_journalist": false }
}

// LocationRequest
{ "postcode": "M5V 2T6" }

// RolesRequest
{
  "is_candidate": true,
  "candidate_election": "toronto-2026-mayor",
  "is_org_representative": false,
  "organization_name": null,
  "is_journalist": true,
  "published_article_url": "https://example.com/article"
}

// VisibilityRequest
{ "visibility": "public" } // public | private
```

**Notes**

- `GET /users/{user_id}` never returns `email`, credentials, or private
  verification data; it returns only `PublicProfile` fields.
- Clearing an attribute via `DELETE /me/profile/attributes/{field}` persists a
  `null` that is distinguishable from "never set" (the field is marked cleared).
- `profile_complete` is computed and persisted server-side from required fields.
- `PUT /me/profile/location` normalizes the postal code and persists the
  resolved `city` and `province`.

---

## 3. Trust, Verification & Role Promotion

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `POST` | `/me/verification/identity` | USER | Start third-party identity verification. |
| `POST` | `/me/verification/identity/callback` | public | Provider webhook/callback for identity result. |
| `GET` | `/me/verification` | USER | Read own per-check verification breakdown. |
| `POST` | `/me/verification/geolocation` | USER | Submit IP/geolocation corroboration check. |
| `POST` | `/claims/candidate/{candidate_id}` | USER | Request ownership of an unmanaged candidate. |
| `POST` | `/claims/organization/{organization_id}` | USER | Request ownership of an organization. |
| `GET` | `/claims/{claim_id}` | USER | Read own claim status. |
| `POST` | `/organizations/{organization_id}/domain-verification` | ORG ADMIN | Start DNS TXT verification. |
| `POST` | `/organizations/{organization_id}/domain-verification/check` | ORG ADMIN | Re-check the DNS TXT record. |
| `GET` | `/admin/promotions` | admin | List pending promotion requests. |
| `POST` | `/admin/promotions/{promotion_id}/decision` | admin | Approve/reject a promotion request. |
| `POST` | `/admin/entities/{entity_type}/{entity_id}/admins` | admin | Grant admin rights over an entity. |
| `DELETE` | `/admin/entities/{entity_type}/{entity_id}/admins/{user_id}` | admin | Revoke admin rights. |

**Data structures**

```jsonc
// IdentityVerificationStartRequest
{ "provider": "stripe_identity", "return_url": "https://app.votesocial.ca/verify/done" }

// IdentityVerificationCallback
{ "provider_reference": "vs_...", "status": "verified", "verified_at": "2025-01-02T00:00:00Z" }

// VerificationBreakdown
{
  "overall": "verified", // unverified | pending | verified | failed
  "checks": {
    "email": { "status": "verified", "at": "2025-01-01T00:00:00Z" },
    "identity": { "status": "verified", "provider": "stripe_identity", "provider_reference": "vs_...", "at": "2025-01-02T00:00:00Z" },
    "geolocation": { "status": "verified", "observed_region": "CA-ON", "at": "2025-01-02T00:00:00Z" },
    "domain": { "status": "not_applicable" }
  }
}

// GeolocationCheckRequest
{ "ip": "203.0.113.7" } // raw IP is not retained beyond the check

// ClaimRequest
{ "evidence": { "email": "candidate@campaign.ca", "note": "Campaign manager" } }

// Claim
{
  "id": "uuid",
  "entity_type": "candidate", // candidate | organization
  "entity_id": "uuid",
  "state": "pending", // pending | approved | rejected
  "evidence": { "email": "candidate@campaign.ca" },
  "created_at": "2025-01-02T00:00:00Z",
  "decided_at": null
}

// DomainVerificationStartResponse
{ "expected_token": "votesocial-verify=abc123", "record_name": "_votesocial.campaign.ca" }

// DomainVerificationResult
{ "verified": true, "observed_record": "votesocial-verify=abc123", "verified_at": "2025-01-02T00:00:00Z" }

// PromotionDecisionRequest
{ "decision": "approve", "reason": "DNS TXT verified" } // approve | reject

// EntityAdminGrant
{ "user_id": "uuid", "entity_type": "organization", "entity_id": "uuid", "granted_at": "2025-01-02T00:00:00Z" }
```

**Notes**

- Promotion to candidate or organization admin requires the stricter
  verification tier; the API rejects privileged actions from accounts that have
  not met it (`403 verification_required`).
- A `PLATFORM ADMIN` decision supersedes regular system behaviour and is
  persisted with reviewer, reason, and effective role grant.
- Candidate profiles and organizations may exist with **no** admin user
  (unmanaged pages) and remain publicly viewable.
- Admin rights are a many-to-many relationship persisted with grant/revoke
  timestamps.
- Verification-derived badges (e.g. `verified_constituent`) are awarded and
  persisted with provenance when a check completes.

---

## 3a. Waitlist & Early Access

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `POST` | `/waitlist` | public | Join the waitlist with an email. |
| `GET` | `/waitlist/status` | public | Read waitlist signup progress for an email. |
| `PATCH` | `/waitlist/progress` | public | Persist multi-step registration progress. |
| `GET` | `/waitlist/election-sets/{set_id}/count` | public | Live count for an election set (only when > 0). |
| `PUT` | `/waitlist/consent` | public | Record launch/election-cycle announcement consent. |
| `GET` | `/admin/waitlist` | admin | Export/measure waitlist signups. |

**Data structures**

```jsonc
// WaitlistSignupRequest
{ "email": "voter@example.com", "acquisition_source": "landing_hero" }

// WaitlistSignup
{
  "id": "uuid",
  "email": "voter@example.com",
  "acquisition_source": "landing_hero",
  "step": "email_captured", // email_captured | credentials_set | profile_setup
  "created_at": "2025-01-02T00:00:00Z"
}

// WaitlistProgressRequest
{ "email": "voter@example.com", "step": "credentials_set", "data": { "auth_method": "google" } }

// ElectionSetCount
{ "set_id": "federal-electoral-districts/35061", "count": 42 } // 404 when count == 0

// WaitlistConsentRequest
{ "email": "voter@example.com", "announcements_opt_in": true }

// WaitlistExport (admin)
{ "items": [ /* WaitlistSignup */ ], "total": 1234, "next_cursor": null }
```

**Notes**

- Waitlist entries are unique per email; a repeat signup returns the existing
  entry (`200`) rather than creating a duplicate.
- The per-election-set counter is sparse: it is only surfaced when greater than
  zero, otherwise the endpoint returns `404`.
- Consent is persisted separately from the signup record.
- Analytics identifiers needed to attribute each signup are persisted for
  admin export.

---

## 4. Civic Geography & Boundary Resolution

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/postal-zones/{postcode}` | USER | Resolve a postal code to its boundaries. |
| `GET` | `/boundaries/{boundary_url}` | USER | Read a boundary and its tier metadata. |
| `GET` | `/boundaries/{boundary_url}/count` | public | Live member/waitlist count (only when > 0). |
| `GET` | `/me/boundaries` | USER | List own confirmed boundary memberships. |
| `PUT` | `/me/boundaries` | USER | Confirm exact election-set memberships. |
| `GET` | `/polling/assignment` | USER | Look up assigned polling subdivision + station. |
| `GET` | `/polling/stations/{station_id}` | USER | Station address, hours, accessibility, coordinates. |
| `GET` | `/polling/id-guide` | USER | Accepted-ID guidance for the viewer's cycle. |
| `POST` | `/admin/imports/geography` | admin | Import/refresh municipalities, postal codes, boundaries, polling. |

**Data structures**

```jsonc
// PostalZoneResolution
{
  "postcode": "M5V 2T6",
  "boundaries": [
    { "url": "/boundaries/federal-electoral-districts/35061/", "name": "Spadina-Fort York", "boundary_set_url": "/boundary-sets/federal-electoral-districts/", "tier": "Federal" },
    { "url": "/boundaries/ontario-provincial/045/", "name": "Spadina-Fort York", "boundary_set_url": "/boundary-sets/ontario-provincial/", "tier": "Provincial" }
  ]
}

// Boundary
{
  "url": "/boundaries/federal-electoral-districts/35061/",
  "name": "Spadina-Fort York",
  "boundary_set_url": "/boundary-sets/federal-electoral-districts/",
  "boundary_set_name": "Federal electoral district",
  "external_id": "35061",
  "tier": "Federal",
  "updated_at": "2025-01-02T00:00:00Z"
}

// BoundaryCount
{ "boundary_url": "/boundaries/federal-electoral-districts/35061/", "count": 128 } // 404 when 0

// ConfirmMembershipsRequest
{ "boundary_urls": ["/boundaries/federal-electoral-districts/35061/", "/boundaries/ontario-provincial/045/"] }

// UserBoundary
{ "user_id": "uuid", "boundary_url": "/boundaries/federal-electoral-districts/35061/", "boundary_set_url": "/boundary-sets/federal-electoral-districts/", "confirmed_at": "2025-01-02T00:00:00Z" }

// PollingAssignment
{
  "subdivision": { "id": "uuid", "name": "045-1" },
  "station": {
    "id": "uuid",
    "name": "Fort York Library",
    "address": "190 Fort York Blvd, Toronto, ON",
    "hours": "09:30-21:30",
    "accessible": true,
    "latitude": 43.6387,
    "longitude": -79.4009
  }
}

// IdGuide
{ "election_cycle_id": "uuid", "accepted_ids": ["Ontario driver's licence", "Utility bill + voter card"] }

// GeographyImportRequest
{ "source": "opennorth", "scope": "federal", "dry_run": false }
```

**Notes**

- Boundaries carry a stable external identifier and canonical URL sourced from
  the OpenNorth Represent API, so imports are idempotent.
- When a postal code overlaps multiple districts at the same tier, the API
  returns all candidates and requires the user to confirm via
  `PUT /me/boundaries`; it never guesses.
- Confirmed memberships persist a confirmation timestamp and the boundary-set
  (tier) they belong to.
- Imports persist provenance and last-updated timestamps.

---

## 5. Elections, Races & Calendar

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/elections` | USER | List election cycles. |
| `GET` | `/elections/{cycle_id}` | USER | Read a cycle with its races. |
| `GET` | `/races` | USER | List races (filter by boundary, tier, cycle). |
| `GET` | `/races/{race_id}` | USER | Read a race. |
| `GET` | `/me/ballot` | USER | Every election on the viewer's ballot. |
| `GET` | `/calendar` | USER | Personalized civic calendar (date-range). |
| `POST` | `/races/{race_id}/events` | CANDIDATE | Publish a campaign event to followers. |
| `POST` | `/races/{race_id}/follow` | USER | Follow a race. |
| `DELETE` | `/races/{race_id}/follow` | USER | Unfollow a race. |
| `GET` | `/races/{race_id}/results` | USER | Election results + turnout (when available). |

**Data structures**

```jsonc
// ElectionCycle
{ "id": "uuid", "name": "Toronto 2026 Municipal", "level": "Municipal", "election_date": "2026-10-26" }

// ElectionRace
{
  "id": "uuid",
  "election_cycle_id": "uuid",
  "boundary_url": "/boundaries/toronto-wards/ward-6/",
  "tier": "Councilor",
  "district_name": "Ward 6 — Etobicoke-Lakeshore",
  "election_date": "2026-10-26"
}

// Ballot
{
  "races": [
    { "race": { /* ElectionRace */ }, "candidates": [ { "id": "uuid", "name": "Jane Doe" } ] }
  ]
}

// CalendarQuery
// GET /calendar?from=2026-10-01&to=2026-10-31&view=weekly
// CivicEvent
{
  "id": "uuid",
  "title": "Advance Poll — Day 1",
  "kind": "advance_poll", // advance_poll | election_day | campaign_event
  "starts_at": "2026-10-10T10:00:00Z",
  "ends_at": "2026-10-10T20:00:00Z",
  "location": "Fort York Library",
  "source_entity": { "type": "candidate", "id": "uuid" },
  "visibility": "public"
}

// CampaignEventCreateRequest
{ "title": "Town Hall", "starts_at": "2026-10-05T18:00:00Z", "ends_at": "2026-10-05T20:00:00Z", "location": "Community Centre", "visibility": "followers" }

// RaceResults
{ "race_id": "uuid", "turnout": 0.42, "results": [ { "candidate_id": "uuid", "votes": 1200 } ] }
```

**Notes**

- `GET /me/ballot` resolves races from the viewer's persisted boundary
  memberships.
- The calendar supports both weekly and monthly views via `?view=` and a
  `from`/`to` date range over persisted events.
- Campaign events persist their owning candidate profile and visibility.
- Following a race persists a subscription so race updates can be delivered
  later.
- Results and turnout are persisted per race so historical races remain
  queryable after election day.

---

## 6. Candidates & Candidate Profiles

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/candidates` | USER | List candidate cards for the viewer's races. |
| `GET` | `/candidates/{candidate_id}` | USER | Read a candidate dossier. |
| `PATCH` | `/candidates/{candidate_id}` | CANDIDATE | Update platform summary / tagline. |
| `GET` | `/candidates/{candidate_id}/files` | USER | List candidate files grouped by type. |
| `POST` | `/candidates/{candidate_id}/files` | CANDIDATE | Upload a candidate file (multipart). |
| `DELETE` | `/candidates/{candidate_id}/files/{file_id}` | CANDIDATE | Delete/replace a file. |
| `GET` | `/candidates/{candidate_id}/survey-answers` | USER | Read standardized survey answers. |
| `PUT` | `/candidates/{candidate_id}/survey-answers/{question_id}` | CANDIDATE | Answer a survey question once. |
| `GET` | `/candidates/compare` | USER | Side-by-side stance matrix. |
| `GET` | `/candidates/{candidate_id}/voting-record` | USER | Incumbent roll-call voting history. |
| `GET` | `/candidates/{candidate_id}/response-rate` | USER | Response-rate scorecard. |
| `GET` | `/candidates/{candidate_id}/clips` | USER | Debate/town-hall clips indexed by issue. |

**Data structures**

```jsonc
// CandidateCard
{
  "id": "uuid",
  "name": "Jane Doe",
  "race_id": "uuid",
  "issue_badges": [ { "issue_id": "uuid", "title": "Housing" } ],
  "organization_badges": [ { "organization_id": "uuid", "name": "Housing Coalition" } ],
  "supporter_counts": { "direct_pledges": 120, "delegated_org_pledges": 80, "unaffiliated_voters": 40 },
  "your_vote": true,
  "is_claimed": true
}

// CandidateDossier
{
  "id": "uuid",
  "name": "Jane Doe",
  "race_id": "uuid",
  "platform_summary": "Affordable housing first.",
  "tagline": "Homes for everyone.",
  "bio_cv_url": "https://cdn.votesocial.ca/files/cv.pdf",
  "files": [ { "id": "uuid", "file_type": "platform_doc", "title": "Platform", "mime_type": "application/pdf", "url": "..." } ],
  "voting_record": [ { "motion": "2024 Budget", "vote": "yes", "voted_at": "2024-03-01T00:00:00Z" } ],
  "is_claimed": true,
  "updated_at": "2025-01-02T00:00:00Z"
}

// CandidateUpdateRequest
{ "platform_summary": "Affordable housing first.", "tagline": "Homes for everyone." }

// SurveyAnswerUpsertRequest
{ "stance": "strong_support", "rationale": "..." } // strong_support | conditional_support | opposes

// StanceMatrix
{
  "policies": [ { "policy_id": "uuid", "title": "Gentle density by-right" } ],
  "candidates": [ { "candidate_id": "uuid", "stances": { "uuid": "strong_support" } } ]
}

// VotingRecordEntry
{ "id": "uuid", "motion": "2024 Budget", "vote": "yes", "voted_at": "2024-03-01T00:00:00Z" }

// ResponseRate
{ "candidate_id": "uuid", "questions_received": 50, "questions_answered": 30, "response_rate": 0.6 }

// DebateClip
{ "id": "uuid", "media_url": "...", "duration_seconds": 30, "issue_ids": ["uuid"] }
```

**Notes**

- Candidate cards derive `issue_badges`, `organization_badges`,
  `supporter_counts`, and `your_vote` from persisted issue links, endorsements,
  and the viewer's own pledge record.
- Survey answers are persisted once per candidate per question and reused across
  every surface that cites them.
- Stances are a normalized value per candidate per policy.
- `is_claimed` reflects the persisted claim state (unmanaged pages are
  viewable).
- Deleting a file persists the removal so stale links stop resolving.

---

## 7. Voting Organizations / Voting Blocks

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/organizations` | USER | List organizations and categories. |
| `GET` | `/organizations/{organization_id}` | USER | Read an organization profile. |
| `POST` | `/organizations` | ORG ADMIN | Create an organization profile. |
| `PATCH` | `/organizations/{organization_id}` | ORG ADMIN | Update an organization profile. |
| `PUT` | `/organizations/{organization_id}/pinned-announcement` | ORG ADMIN | Set the pinned official announcement. |
| `GET` | `/organizations/{organization_id}/endorsements` | USER | Read endorsed slate + grades. |
| `PUT` | `/organizations/{organization_id}/endorsements` | ORG ADMIN | Publish endorsed slate + grades. |
| `GET` | `/organizations/{organization_id}/alignment` | USER | Aligned vs. independent voter counts. |
| `POST` | `/organizations/{organization_id}/broadcasts` | ORG ADMIN | Send opt-in blast to subscribers. |
| `POST` | `/organizations/{organization_id}/subscribe` | USER | Subscribe to an organization. |
| `DELETE` | `/organizations/{organization_id}/subscribe` | USER | Unsubscribe. |
| `GET` | `/organizations/{organization_id}/voter-guides` | USER | Read organization voter guides. |

**Data structures**

```jsonc
// Organization
{
  "id": "uuid",
  "name": "Housing Coalition",
  "category": "advocacy",
  "verified_domain": "housingcoalition.ca",
  "subscriber_count": 540,
  "pinned_announcement": { "post_id": "uuid" }
}

// OrganizationCreateRequest
{ "name": "Housing Coalition", "category": "advocacy" }

// Endorsement
{ "organization_id": "uuid", "candidate_id": "uuid", "race_id": "uuid", "grade": "A", "endorsed": true }

// EndorsementUpsertRequest
{ "endorsements": [ { "candidate_id": "uuid", "race_id": "uuid", "grade": "A", "endorsed": true } ] }

// AlignmentCounts
{ "organization_id": "uuid", "aligned_voters": 320, "independent_voters": 180 }

// BroadcastRequest
{ "subject": "Endorsement announcement", "body": "...", "audience": { "boundary_url": "/boundaries/toronto-wards/ward-6/" } }

// Broadcast
{ "id": "uuid", "organization_id": "uuid", "audience": { "boundary_url": "..." }, "status": "queued", "created_at": "2025-01-02T00:00:00Z" }

// VoterGuide
{ "id": "uuid", "organization_id": "uuid", "boundary_url": "/boundaries/toronto-wards/ward-6/", "race_id": "uuid", "content": "..." }
```

**Notes**

- Endorsements link organization, candidate, race, and grade; reads are scoped
  to the viewer's races.
- Alignment counts are derived from persisted pledge and membership data; the
  "unaffiliated voter" count is derived from pledges that name no organization.
- Broadcasts persist the broadcast, its audience selection, and delivery status;
  they only reach consenting subscribers.
- Subscriptions persist state and a mute flag.

---

## 8. Issues (Global Scope)

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/issues` | USER | Searchable feed ranked by recent activity. |
| `POST` | `/issues` | USER | Create a global issue. |
| `GET` | `/issues/{issue_id}` | USER | Read an issue with attached policies. |
| `PATCH` | `/issues/{issue_id}` | USER | Update an authored issue. |
| `DELETE` | `/issues/{issue_id}` | USER | Delete an authored issue. |
| `POST` | `/issues/{issue_id}/vote` | USER | Upvote/downvote an issue. |
| `DELETE` | `/issues/{issue_id}/vote` | USER | Remove own vote. |
| `GET` | `/issues/top` | USER | Simplified "top issues by vote" list. |

**Data structures**

```jsonc
// Issue
{
  "id": "uuid",
  "slug": "housing-gentle-density",
  "title": "Housing & Gentle Density",
  "author_user_id": "uuid",
  "on_behalf_of": { "type": "candidate", "id": "uuid" }, // nullable
  "global_popularity_score": 1200,
  "local_vote_count": 84,
  "last_activity_at": "2025-01-02T00:00:00Z",
  "your_vote": 1, // 1 | -1 | 0
  "policies": [ { "id": "uuid", "title": "By-right gentle density" } ]
}

// IssueCreateRequest
{ "title": "Housing & Gentle Density", "slug": "housing-gentle-density", "on_behalf_of": { "type": "organization", "id": "uuid" } }

// IssueVoteRequest
{ "value": 1 } // 1 | -1

// IssueVote
{ "issue_id": "uuid", "user_id": "uuid", "value": 1, "created_at": "2025-01-02T00:00:00Z" }
```

**Notes**

- Slugs are unique; a duplicate slug returns `409 slug_taken`.
- Updates/deletes enforce authorship (or admin delegation) before allowing the
  change.
- Publishing on behalf of a candidate profile or organization persists both the
  acting user and the on-behalf-of entity.
- One vote per user per issue; the aggregate score is maintained server-side.
- `global_popularity_score` and `local_vote_count` are both persisted so the
  same issue can rank differently in different jurisdictions.
- `GET /issues?q=` supports keyword text search over titles and summaries.

---

## 9. Policies (Jurisdiction-Scoped)

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/policies` | USER | List policies within the viewer's jurisdictional slice. |
| `POST` | `/policies` | USER | Create a policy tagged to a parent issue. |
| `GET` | `/policies/{policy_id}` | USER | Read a policy. |
| `PATCH` | `/policies/{policy_id}` | USER | Update an authored policy. |
| `DELETE` | `/policies/{policy_id}` | USER | Delete an authored policy. |
| `PUT` | `/policies/{policy_id}/stances/{candidate_id}` | CANDIDATE | Attach an explicit candidate stance. |
| `GET` | `/policies/by-tier` | USER | Issues with active policies at a governance tier. |
| `PUT` | `/policies/{policy_id}/race` | USER | Link a policy to the race that debates it. |

**Data structures**

```jsonc
// Policy
{
  "id": "uuid",
  "issue_id": "uuid",
  "author_user_id": "uuid",
  "on_behalf_of": { "type": "organization", "id": "uuid" }, // nullable
  "governance_tier": "Municipal", // Regional | Councilor | Mayoral | Provincial | Federal
  "boundary_url": "/boundaries/toronto-wards/ward-6/",
  "code": "HOUS-01",
  "title": "By-right gentle density",
  "summary": "Allow 4-plexes by right in low-rise neighbourhoods.",
  "stance": "support", // optional stance/position metadata
  "race_id": "uuid" // nullable
}

// PolicyCreateRequest
{
  "issue_id": "uuid",
  "governance_tier": "Municipal",
  "boundary_url": "/boundaries/toronto-wards/ward-6/",
  "code": "HOUS-01",
  "title": "By-right gentle density",
  "summary": "Allow 4-plexes by right in low-rise neighbourhoods.",
  "stance": "support"
}

// CandidateStanceRequest
{ "stance": "strong_support" } // strong_support | conditional_support | opposes

// TierIssues
{ "governance_tier": "Municipal", "issues": [ { "issue_id": "uuid", "title": "Housing", "policy_count": 3 } ] }
```

**Notes**

- Every policy read is boundary-scoped to the viewer's verified jurisdictional
  slice; out-of-slice reads return `404`.
- Writes enforce authorship and boundary scope.
- A policy persists its own optional `stance` in addition to any per-candidate
  stance.
- Verified candidate Q&A replies cite policies via persisted reply-to-policy
  citation links (see [§10](#10-posts-threads--forum)).

---

## 10. Posts, Threads & Forum

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/posts` | USER | List posts (filter by issue, policy, boundary, entity). |
| `POST` | `/posts` | USER | Create a post with attachments. |
| `GET` | `/posts/{post_id}` | USER | Read a post. |
| `PATCH` | `/posts/{post_id}` | USER | Edit own post (persists edit history). |
| `DELETE` | `/posts/{post_id}` | USER | Soft-delete own post. |
| `GET` | `/posts/{post_id}/replies` | USER | Read threaded replies. |
| `POST` | `/posts/{post_id}/vote` | USER | Upvote/downvote a post. |
| `DELETE` | `/posts/{post_id}/vote` | USER | Remove own vote. |
| `POST` | `/posts/{post_id}/official` | CANDIDATE / ORG ADMIN | Mark a reply as an official response. |
| `POST` | `/posts/{post_id}/pin` | CANDIDATE / ORG ADMIN | Pin a post within own forum. |
| `POST` | `/posts/{post_id}/report` | USER | Report a post. |
| `POST` | `/admin/posts/{post_id}/moderate` | admin | Hide/restore/remove a post. |

**Data structures**

```jsonc
// Post
{
  "id": "uuid",
  "author_user_id": "uuid",
  "parent_post_id": null,
  "on_behalf_of": { "type": "candidate", "id": "uuid" }, // nullable
  "attachments": {
    "issue_id": "uuid",
    "policy_id": null,
    "candidate_profile_id": null,
    "organization_id": null,
    "boundary_url": "/boundaries/toronto-wards/ward-6/"
  },
  "title": "Why density matters here",
  "content": "...",
  "is_pinned": false,
  "is_official": false,
  "vote_score": 12,
  "recent_activity_at": "2025-01-02T00:00:00Z",
  "moderation": { "verdict": "clean", "score": 0.02 },
  "created_at": "2025-01-02T00:00:00Z",
  "edited_at": null
}

// PostCreateRequest
{
  "title": "Why density matters here",
  "content": "...",
  "parent_post_id": null,
  "attachments": { "issue_id": "uuid", "boundary_url": "/boundaries/toronto-wards/ward-6/" }
}

// PostVoteRequest
{ "value": 1 }

// ReportRequest
{ "reason": "harassment" }

// ModerationRequest
{ "action": "hide", "reason": "harassment" } // hide | restore | remove
```

**Notes**

- Posts may attach to an issue, a policy, a candidate, an organization, or a
  boundary; all applicable references are persisted.
- Replies persist the parent-post link so threads are reconstructable; replies
  are ordered by persisted activity and vote score.
- Edits persist edit history; deletes are soft-deletes so moderation and audit
  remain possible.
- Post creation enforces boundary membership: a user may only post in forums for
  boundaries they have verified.
- The SYSTEM auto-assigns a boundary to a post when it can be inferred and
  persists the assignment for scoped feeds.
- Official responses persist the official flag and the responding entity.
- Automated content moderation runs on new posts and persists the verdict and
  score alongside the content.
- Reports persist reason and resolution state; admin moderation persists the
  action, actor, and reason.

---

## 11. Pledges (Voter & Organization)

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/pledges` | USER | List own pledges. |
| `POST` | `/pledges/voter` | VOTER | Pledge support to a candidate or organization. |
| `PATCH` | `/pledges/voter/{pledge_id}` | VOTER | Change visibility or target before the election. |
| `DELETE` | `/pledges/voter/{pledge_id}` | VOTER | Withdraw a pledge. |
| `POST` | `/pledges/org` | ORG ADMIN | Pledge organization support to a candidate. |
| `DELETE` | `/pledges/org/{pledge_id}` | ORG ADMIN | Withdraw an organization pledge. |
| `GET` | `/races/{race_id}/pledge-counts` | USER | Aggregate pledge counts per candidate/org. |

**Data structures**

```jsonc
// VoterPledgeRequest
{
  "election_race_id": "uuid",
  "target": { "type": "candidate", "id": "uuid" }, // XOR organization
  "visibility": "public" // public | anonymous
}

// VoterPledge
{
  "id": "uuid",
  "user_id": "uuid",
  "election_race_id": "uuid",
  "candidate_profile_id": "uuid",
  "organization_id": null,
  "visibility": "public",
  "pledged_at": "2025-01-02T00:00:00Z"
}

// OrgPledgeRequest
{ "election_race_id": "uuid", "candidate_profile_id": "uuid" }

// OrgPledge
{
  "id": "uuid",
  "organization_id": "uuid",
  "election_race_id": "uuid",
  "candidate_profile_id": "uuid",
  "passed_through_pledge_count": 80,
  "pledged_at": "2025-01-02T00:00:00Z"
}

// PledgeCounts
{
  "race_id": "uuid",
  "candidates": [ { "candidate_id": "uuid", "direct_pledges": 120, "delegated_org_pledges": 80 } ],
  "organizations": [ { "organization_id": "uuid", "pledges": 200 } ]
}
```

**Notes**

- At most one voter pledge per voter per race; a second pledge in the same race
  returns `409 pledge_exists` (use `PATCH` to change it).
- A voter pledge targets either a candidate or an organization (mutually
  exclusive); the delegated organization pledge is persisted with that
  constraint.
- Visibility is persisted; identity is only exposed when `public`.
- At most one organization pledge per race; organizations can only pledge to
  candidates.
- The pass-through count of voter pledges held by an organization in a race is
  persisted so delegated support is visible on the candidate.
- Casting a pledge awards karma and persists a linked ledger entry.
- Candidate profiles persist `direct_pledge_count` and
  `delegated_org_pledge_count` separately.

---

## 12. Lawn Signs, Volunteering & Supporter Actions

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `POST` | `/lawn-signs` | VOTER | Request a lawn sign / window poster. |
| `GET` | `/lawn-signs` | CANDIDATE | List sign requests (grouped/sorted by street). |
| `PATCH` | `/lawn-signs/{request_id}` | CANDIDATE | Update request status. |
| `GET` | `/volunteer-shifts` | USER | List volunteer/canvass shifts. |
| `POST` | `/volunteer-shifts` | CANDIDATE | Publish a volunteer/canvass shift. |
| `POST` | `/volunteer-shifts/{shift_id}/rsvp` | VOTER | RSVP to a shift. |
| `DELETE` | `/volunteer-shifts/{shift_id}/rsvp` | VOTER | Cancel an RSVP. |
| `GET` | `/volunteer-shifts/{shift_id}/roster` | CANDIDATE | Roster of volunteers for an event. |

**Data structures**

```jsonc
// LawnSignRequestCreate
{ "candidate_profile_id": "uuid", "address": "12 Example St, Toronto, ON", "postcode": "M5V 2T6" }

// LawnSignRequest
{
  "id": "uuid",
  "candidate_profile_id": "uuid",
  "voter_user_id": "uuid",
  "address": "12 Example St, Toronto, ON",
  "street": "Example St",
  "status": "queued", // queued | delivered | declined
  "created_at": "2025-01-02T00:00:00Z"
}

// LawnSignStatusUpdate
{ "status": "delivered" }

// VolunteerShiftCreateRequest
{ "title": "Door-knocking — Ward 6", "starts_at": "2026-10-05T10:00:00Z", "ends_at": "2026-10-05T13:00:00Z", "location": "Meet at park", "capacity": 20 }

// VolunteerShift
{ "id": "uuid", "candidate_profile_id": "uuid", "title": "Door-knocking — Ward 6", "starts_at": "2026-10-05T10:00:00Z", "ends_at": "2026-10-05T13:00:00Z", "location": "Meet at park", "capacity": 20 }

// VolunteerRsvp
{ "id": "uuid", "shift_id": "uuid", "user_id": "uuid", "created_at": "2025-01-02T00:00:00Z" }
```

**Notes**

- Sign requests persist the voter's verified address context and status; each
  status transition is persisted.
- Requests are grouped and sorted by street using persisted address data.
- RSVPs are persisted linked to the voter and the event; cancellation is
  persisted.
- Shifts persist their owning campaign, time window, location, and capacity.

---

## 13. Testimonials & Endorsements

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/testimonials` | USER | List testimonials for a candidate. |
| `POST` | `/testimonials` | VOTER | Write a testimonial for a candidate. |
| `PATCH` | `/testimonials/{testimonial_id}` | VOTER | Edit own testimonial. |
| `DELETE` | `/testimonials/{testimonial_id}` | VOTER | Delete own testimonial. |
| `POST` | `/testimonials/{testimonial_id}/feature` | CANDIDATE | Feature a testimonial on the profile. |
| `POST` | `/testimonials/{testimonial_id}/report` | USER | Report an abusive testimonial. |

**Data structures**

```jsonc
// TestimonialCreateRequest
{ "candidate_profile_id": "uuid", "body": "Jane showed up for our street." }

// Testimonial
{
  "id": "uuid",
  "candidate_profile_id": "uuid",
  "author_user_id": "uuid",
  "author_attribution": "Ada L.", // limited to what the author made public
  "body": "Jane showed up for our street.",
  "verification_basis": "verified_constituent",
  "is_featured": false,
  "created_at": "2025-01-02T00:00:00Z"
}

// FeatureRequest
{ "featured": true }

// ReportRequest
{ "reason": "abusive" }
```

**Notes**

- Testimonials are restricted to verified constituents of the relevant
  boundary; the verification basis is persisted per testimonial.
- Edits/deletes enforce authorship.
- Reads return author attribution limited to what the author made public,
  ordered by recency.
- Featuring a testimonial persists the featured selection.
- Reports are persisted for moderation.

---

## 14. Messaging & Direct Communication

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/messages/threads` | USER | List own message threads. |
| `POST` | `/messages/threads` | USER | Start a conversation with a candidate/org. |
| `GET` | `/messages/threads/{thread_id}` | USER | Read a thread (participants only). |
| `POST` | `/messages/threads/{thread_id}/messages` | USER | Send a message in a thread. |
| `POST` | `/messages/threads/{thread_id}/read` | USER | Mark thread read/unread. |
| `POST` | `/messages/blocks` | USER | Block/mute a user or entity. |
| `DELETE` | `/messages/blocks/{block_id}` | USER | Unblock. |

**Data structures**

```jsonc
// ThreadCreateRequest
{ "recipient": { "type": "candidate", "id": "uuid" }, "subject": "Question about housing" }

// MessageThread
{
  "id": "uuid",
  "participants": [ { "type": "user", "id": "uuid" }, { "type": "candidate", "id": "uuid" } ],
  "subject": "Question about housing",
  "last_activity_at": "2025-01-02T00:00:00Z",
  "unread": true
}

// MessageCreateRequest
{ "body": "What is your plan for Ward 6?" }

// Message
{
  "id": "uuid",
  "thread_id": "uuid",
  "sender": { "type": "user", "id": "uuid" },
  "responding_entity": { "type": "candidate", "id": "uuid" }, // nullable
  "body": "What is your plan for Ward 6?",
  "created_at": "2025-01-02T00:00:00Z"
}

// ReadStateRequest
{ "read": true }

// BlockRequest
{ "target": { "type": "user", "id": "uuid" } }
```

**Notes**

- Only thread participants can read a thread; the participant list is persisted
  and used for authorization.
- Threads are ordered by most recent activity; per-user read state is persisted.
- Replies persist the responding entity in the same thread.
- Blocks are persisted so messages from blocked senders are rejected or hidden.
- Outbound messaging is rate-limited per sender; the counters used to enforce
  the limit are persisted.
- Starting a conversation from a candidate profile persists the thread with the
  candidate/organization as the recipient entity.

---

## 15. Subscriptions & Notifications

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/subscriptions` | USER | List followed targets (dashboard list). |
| `POST` | `/subscriptions` | USER | Follow a candidate/org/race/issue/user. |
| `DELETE` | `/subscriptions/{subscription_id}` | USER | Unfollow. |
| `PATCH` | `/subscriptions/{subscription_id}` | USER | Mute/unmute a subscription. |
| `GET` | `/notifications/settings` | USER | Read notification preferences. |
| `PUT` | `/notifications/settings` | USER | Update channel + event preferences. |
| `GET` | `/notifications` | USER | List delivered notifications. |
| `POST` | `/notifications/{notification_id}/read` | USER | Mark a notification read. |

**Data structures**

```jsonc
// SubscriptionCreateRequest
{ "target": { "type": "issue", "id": "uuid" } } // candidate | organization | election | issue | user

// Subscription
{
  "id": "uuid",
  "subscriber_user_id": "uuid",
  "target_type": "issue",
  "target_id": "uuid",
  "is_muted": false,
  "subscribed_at": "2025-01-02T00:00:00Z"
}

// MuteRequest
{ "is_muted": true }

// NotificationSettings
{
  "channel_preferences": { "email": true, "push": false, "in_app": true, "digest_frequency": "weekly" },
  "event_subscriptions": { "replies": true, "race_updates": true, "pledge_shifts": false, "badges": true, "election_reminders": true },
  "updated_at": "2025-01-02T00:00:00Z"
}

// Notification
{
  "id": "uuid",
  "user_id": "uuid",
  "kind": "election_reminder", // election_reminder | advance_poll | reply | race_update | pledge_shift | badge
  "payload": { "race_id": "uuid", "polling_station_id": "uuid" },
  "delivery_state": "delivered", // scheduled | delivered | failed
  "created_at": "2025-01-02T00:00:00Z",
  "read": false
}
```

**Notes**

- One subscription record per target, discriminated by `target_type`.
- Mute is persisted separately from the subscription (muting does not unfollow).
- Channel and event-level preferences are persisted per user.
- Election-day and advance-poll reminders are persisted as scheduled
  notifications with delivery state.
- Broadcast opt-in is persisted so blasts only reach consenting subscribers.
- Notification fan-out runs as background jobs; job state is persisted so
  failures are retried rather than lost, and delivery attempts/outcomes are
  recorded for retry and audit.

---

## 16. Karma, Badges & Reputation

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/me/karma` | USER | Read own karma total + history. |
| `GET` | `/badges` | USER | List badge definitions. |
| `GET` | `/badges/{slug}` | USER | Read a badge definition. |
| `GET` | `/me/badges` | USER | List own earned badges. |
| `POST` | `/me/badges/{badge_id}/feature` | USER | Feature a badge on the profile. |
| `POST` | `/admin/badges` | admin | Create a badge definition. |
| `PATCH` | `/admin/badges/{slug}` | admin | Update/retire a badge definition. |

**Data structures**

```jsonc
// KarmaSummary
{
  "user_id": "uuid",
  "total": 340,
  "history": [
    { "id": "uuid", "delta": 5, "reason_code": "post_upvoted", "source_entity_type": "post_vote", "source_entity_id": "uuid", "created_at": "2025-01-02T00:00:00Z" }
  ]
}

// BadgeDefinition
{
  "slug": "first_pledge",
  "title": "First Pledge",
  "description": "Cast your first vote pledge.",
  "category": "participation", // participation | reputation | verification | milestone
  "karma_threshold": null,
  "icon_url": "https://cdn.votesocial.ca/badges/first_pledge.svg",
  "active": true
}

// BadgeDefinitionCreateRequest
{ "slug": "civic_contributor", "title": "Civic Contributor", "description": "...", "category": "reputation", "karma_threshold": 100, "icon_url": "..." }

// UserBadge
{ "id": "uuid", "user_id": "uuid", "badge_slug": "first_pledge", "is_featured_on_profile": false, "awarded_at": "2025-01-02T00:00:00Z" }

// FeatureBadgeRequest
{ "featured": true }
```

**Notes**

- Karma is an append-only ledger; the total is derived from persisted rows, each
  with a reason code and source reference.
- Badge definitions are persisted separately from per-user awards so definitions
  can evolve without rewriting history.
- Threshold-based badges are awarded automatically; the award event is persisted
  so a badge is not granted twice.
- Retiring a badge persists its inactive state without deleting historical
  awards.

---

## 17. Files & Media

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `POST` | `/files` | USER | Upload a file (multipart). |
| `GET` | `/files/{file_id}` | USER | Read file metadata. |
| `GET` | `/files/{file_id}/content` | USER | Stream file content. |
| `DELETE` | `/files/{file_id}` | USER | Delete a file you own. |
| `GET` | `/files` | USER | Browse files for a candidate/organization, grouped by type. |

**Data structures**

```jsonc
// FileUpload (multipart form fields)
// file: binary, file_type: avatar|bio_cv|platform_doc|media_clip|disclosure,
// title: string, owner: { type: "candidate", id: "uuid" }

// File
{
  "id": "uuid",
  "uploaded_by_user_id": "uuid",
  "owner": { "type": "candidate", "id": "uuid" }, // candidate | organization | user
  "file_type": "platform_doc",
  "title": "Platform 2026",
  "mime_type": "application/pdf",
  "url": "https://cdn.votesocial.ca/files/uuid.pdf",
  "validation": { "ok": true, "reason": null },
  "uploaded_at": "2025-01-02T00:00:00Z"
}
```

**Notes**

- Uploads are only permitted on behalf of entities the caller administers;
  ownership is enforced on write.
- File type and size are validated on upload; the validation outcome is
  persisted.
- Deleting a file persists the deletion so the URL stops resolving.
- Browsing returns files grouped by `file_type`, each with title and MIME type
  so downloads can be labelled and filtered.
- The owning-entity reference is persisted alongside the uploader.

---

## 18. Search, Discovery & Feeds

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/search` | USER | Keyword search across issues, policies, posts, candidates, orgs. |
| `GET` | `/feed` | USER | Personalized feed (preferences + popularity + recency). |
| `GET` | `/feed/issues` | USER | Issue feed filtered by tier and boundary. |
| `POST` | `/feed/priorities-quiz` | USER | Submit priorities quiz, get ranked candidates/guides. |
| `GET` | `/feed/ballot-card` | USER | Generate a shareable personal ballot card. |
| `GET` | `/feed/trending` | USER | Trending issues by velocity within a boundary. |

**Data structures**

```jsonc
// SearchQuery
// GET /search?q=housing&types=issue,policy,post&boundary_url=...&limit=20&cursor=...
// SearchResults
{
  "items": [
    { "type": "issue", "id": "uuid", "title": "Housing & Gentle Density", "score": 0.92 }
  ],
  "next_cursor": null
}

// FeedItem
{ "type": "issue", "id": "uuid", "rank_score": 0.87, "reason": "popular_in_boundary" }

// PrioritiesQuizRequest
{ "priorities": [ { "issue_id": "uuid", "weight": 3 } ] }

// PrioritiesQuizResult
{
  "ranked_candidates": [ { "candidate_id": "uuid", "match_score": 0.81 } ],
  "ranked_guides": [ { "guide_id": "uuid", "match_score": 0.77 } ]
}

// BallotCard
{
  "id": "uuid",
  "boundary_url": "/boundaries/toronto-wards/ward-6/",
  "selections": [ { "race_id": "uuid", "candidate_id": "uuid", "endorsements": ["uuid"] } ],
  "share_url": "https://votesocial.ca/b/uuid"
}

// TrendingIssue
{ "issue_id": "uuid", "boundary_url": "...", "velocity": 12.4, "window": "24h" }
```

**Notes**

- Search supports keyword matching over persisted content.
- The personalized feed persists the signals (votes, activity timestamps,
  preferences) needed to compute its ranking.
- Issue feed filtering enforces the same boundary/tier scoping rules as direct
  reads.
- The priorities quiz persists the user's stated priorities and the resulting
  match scores.
- The ballot card persists the selections behind it so it can be regenerated.
- Trending velocity is computed from persisted time-series vote data.

---

## 19. Semantic Search & Embeddings (pgvector)

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/search/semantic` | USER | Nearest-neighbour semantic search over civic content. |
| `GET` | `/search/related` | USER | Find related issues/policies by meaning. |
| `POST` | `/admin/embeddings/reindex` | admin | Trigger re-embedding of changed content. |
| `POST` | `/admin/embeddings/backfill` | admin | Backfill embeddings for imported content. |

**Data structures**

```jsonc
// SemanticSearchQuery
// GET /search/semantic?q=affordable+housing&types=issue,policy&boundary_url=...&limit=10
// SemanticSearchResults
{
  "items": [
    { "type": "policy", "id": "uuid", "title": "By-right gentle density", "distance": 0.12 }
  ],
  "model": "text-embedding-3-small",
  "dimensions": 1536
}

// RelatedResults
{ "items": [ { "type": "issue", "id": "uuid", "title": "Transit & Mobility", "distance": 0.18 } ] }

// EmbeddingRecord (internal, persisted in the unified schema)
{
  "id": "uuid",
  "source_type": "policy", // issue | policy | post | candidate_profile | voting_organization
  "source_id": "uuid",
  "model_name": "text-embedding-3-small",
  "dimensions": 1536,
  "source_revision": 3,
  "embedding": "[0.01,0.02,...]" // pgvector column
}

// ReindexRequest
{ "source_types": ["issue", "policy"], "since": "2025-01-01T00:00:00Z" }

// BackfillRequest
{ "source_types": ["post"], "batch_size": 500 }
```

**Notes**

- Embeddings for issues, policies, posts, candidate summaries, and organization
  descriptions are persisted in the **same unified PostgreSQL schema** using the
  `pgvector` extension — there is no separate vector store.
- Semantic search returns nearest-neighbour results with boundary scoping
  applied.
- Embedding metadata (model name, dimensions, source revision) is persisted so
  results stay reproducible.
- Content is re-embedded when its source text changes; the embedding version is
  persisted so stale vectors are identifiable.
- Backfill runs as a background job; progress is persisted so partial runs can
  resume.

---

## 20. Journalist & Press Tools

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `POST` | `/press/role` | JOURNALIST | Declare journalist role with article URL. |
| `GET` | `/press/archive` | JOURNALIST | Timestamped archive of stances, answers, votes. |
| `GET` | `/press/velocity` | JOURNALIST | Riding-level issue velocity data. |
| `GET` | `/press/compare` | JOURNALIST | Compare stated stances vs. roll-call votes. |
| `GET` | `/public/widgets/riding-summary` | public | Embeddable live riding summary widget. |

**Data structures**

```jsonc
// JournalistRoleRequest
{ "published_article_url": "https://example.com/article" }

// JournalistRole
{ "user_id": "uuid", "published_article_url": "https://example.com/article", "verification_state": "pending" }

// ArchiveQuery
// GET /press/archive?candidate_id=uuid&from=2024-01-01&to=2025-01-01&types=stance,answer,vote
// ArchiveEntry
{
  "type": "answer", // stance | answer | vote
  "candidate_id": "uuid",
  "record_id": "uuid",
  "content": "...",
  "created_at": "2024-06-01T00:00:00Z",
  "edited_at": null
}

// VelocityData
{ "boundary_url": "/boundaries/toronto-wards/ward-6/", "issues": [ { "issue_id": "uuid", "velocity": 12.4, "window": "24h" } ] }

// StanceVoteComparison
{
  "candidate_id": "uuid",
  "comparisons": [ { "policy_id": "uuid", "stated_stance": "strong_support", "recorded_vote": "no", "voted_at": "2024-03-01T00:00:00Z" } ]
}

// RidingSummaryWidget (public, read-only)
{
  "boundary_url": "/boundaries/toronto-wards/ward-6/",
  "cycle_id": "uuid",
  "top_issues": [ { "issue_id": "uuid", "title": "Housing", "votes": 84 } ],
  "candidates": [ { "candidate_id": "uuid", "name": "Jane Doe", "pledges": 120 } ]
}
```

**Notes**

- The journalist role claim and its verification state are persisted.
- Every authored record carries immutable timestamps so the archive cannot be
  silently rewritten.
- Velocity data is the same persisted aggregate used by the in-app heatmaps.
- The public widget endpoint is read-only and scoped to a boundary and cycle; it
  serves the same persisted aggregates as the in-app views.

---

## 21. Administration, Moderation & Audit

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/admin/reports` | admin | List open reports. |
| `POST` | `/admin/reports/{report_id}/resolve` | admin | Resolve a report/appeal. |
| `POST` | `/admin/imports/candidates` | admin | Pre-populate candidates from official sources. |
| `POST` | `/admin/imports/organizations` | admin | Pre-populate known organizations/NGOs. |
| `POST` | `/admin/imports/election-cycles` | admin | Maintain the election-cycle database. |
| `GET` | `/admin/ownership-rules` | admin | Read admin-ownership rules. |
| `PUT` | `/admin/ownership-rules` | admin | Define admin-ownership rules. |
| `GET` | `/admin/audit-log` | admin | Read the append-only audit log. |
| `GET` | `/admin/jobs` | admin | List background jobs and outcomes. |

**Data structures**

```jsonc
// Report
{ "id": "uuid", "target": { "type": "post", "id": "uuid" }, "reason": "harassment", "state": "open", "created_at": "2025-01-02T00:00:00Z" }

// ResolveReportRequest
{ "resolution": "actioned", "note": "Post hidden" } // actioned | dismissed

// CandidateImportRequest
{ "source": "elections_canada", "scope": "federal", "dry_run": false }

// OrganizationImportRequest
{ "source": "seed", "records": [ { "name": "Housing Coalition", "category": "advocacy" } ] }

// ElectionCycleImportRequest
{ "source": "municipal", "cycles": [ { "name": "Toronto 2026", "level": "Municipal", "election_date": "2026-10-26" } ] }

// OwnershipRules
{ "rules": [ { "entity_type": "candidate", "requires": ["email_verified", "identity_verified"] } ] }

// AuditLogEntry
{
  "id": "uuid",
  "actor_user_id": "uuid",
  "action": "post.moderate",
  "target": { "type": "post", "id": "uuid" },
  "reason": "harassment",
  "metadata": { "correlation_id": "..." },
  "created_at": "2025-01-02T00:00:00Z"
}

// BackgroundJob
{ "id": "uuid", "kind": "import", "state": "running", "progress": 0.4, "created_at": "2025-01-02T00:00:00Z" }
```

**Notes**

- Every administrative action is persisted with actor, target, and reason.
- Resolving a report persists the resolution and notifies affected users.
- Imports persist each imported record with its source and import provenance;
  seeded organizations persist category and source so they can be reconciled on
  later imports.
- The ownership rule set is persisted and evaluated by promotion checks.
- The audit log is append-only and lives in the same unified schema.
- Role-based authorization on every write is derived from persisted role grants.

---

## 22. Platform-Wide Non-Functional Requirements

| Method | Path | Actor | Description |
| --- | --- | --- | --- |
| `GET` | `/health` | public | Liveness probe. |
| `GET` | `/ready` | public | Readiness probe (DB connectivity). |

**Cross-cutting data structures**

```jsonc
// Paginated<T> — envelope for every collection endpoint
{
  "items": [ /* T */ ],
  "next_cursor": "opaque-or-null",
  "total": 1234
}

// ErrorResponse — every error response
{
  "error": {
    "code": "validation_failed", // stable machine-readable code
    "message": "postcode is required",
    "details": [ { "field": "postcode", "issue": "required" } ],
    "correlation_id": "uuid"
  }
}

// HealthResponse
{ "status": "ok", "version": "0.1.0" }
```

**Notes**

- `GET /health` and `GET /ready` persist nothing that cannot be reconstructed
  from the unified schema.
- All request payloads are validated at the API boundary; only validated data is
  persisted.
- Every collection endpoint returns a `Paginated<T>` envelope with stable sort
  keys (ids, timestamps) so pagination is deterministic.
- Schema changes run as versioned migrations against the single unified schema;
  applied-migration state is persisted (`_sqlx_migrations`).
- Long-running work (imports, embeddings, notifications, moderation) runs as
  background jobs; job state is persisted for retry and observability.
- Structured logs and metrics are recorded for every request; correlation
  identifiers are persisted so a user action can be traced end to end.
- All relational and vector data live in one PostgreSQL database (the pinned
  single unified schema); every object in the traceability table below lives in
  that same schema — there is no second database and no separate vector store.
- The same persisted aggregates are exposed to in-app views and to public
  read-only widgets, persisted once so the two surfaces cannot disagree.

---

## Traceability to FEATURES.md

Each API section maps one-to-one to a feature section in
[`../FEATURES.md`](../FEATURES.md). The `Primary schema objects` column names the
tables (in the single unified schema) that back the endpoints.

| API section | FEATURES.md section | Primary schema objects |
| --- | --- | --- |
| 1. Identity, Account & Session | 1. Identity, Account & Session | `user`, `user_credential`, `oauth_identity`, `session`, `audit_log` |
| 2. Personal Profile | 2. Personal Profile | `user`, `user_profile`, `file` |
| 3. Trust, Verification & Role Promotion | 3. Trust, Verification & Role Promotion | `verification`, `domain_verification`, `entity_admin`, `entity_claim` |
| 3a. Waitlist & Early Access | 3a. Waitlist & Early Access | `waitlist_signup`, `boundary` |
| 4. Civic Geography & Boundary Resolution | 4. Civic Geography & Boundary Resolution | `postal_zone`, `boundary`, `user_boundary`, `polling_subdivision`, `polling_station` |
| 5. Elections, Races & Calendar | 5. Elections, Races & Calendar | `election_cycle`, `election_race`, `civic_event`, `election_result` |
| 6. Candidates & Candidate Profiles | 6. Candidates & Candidate Profiles | `candidate_profile`, `candidate_survey_answer`, `voting_record`, `file` |
| 7. Voting Organizations / Voting Blocks | 7. Voting Organizations / Voting Blocks | `voting_organization`, `org_endorsement`, `voter_guide` |
| 8. Issues (Global Scope) | 8. Issues (Global Scope) | `issue`, `issue_vote` |
| 9. Policies (Jurisdiction-Scoped) | 9. Policies (Jurisdiction-Scoped) | `policy`, `policy_stance` |
| 10. Posts, Threads & Forum | 10. Posts, Threads & Forum | `post`, `post_vote`, `moderation_action` |
| 11. Pledges (Voter & Organization) | 11. Pledges (Voter & Organization) | `voter_pledge`, `org_pledge` |
| 12. Lawn Signs, Volunteering & Supporter Actions | 12. Lawn Signs, Volunteering & Supporter Actions | `lawn_sign_request`, `volunteer_shift`, `volunteer_rsvp` |
| 13. Testimonials & Endorsements | 13. Testimonials & Endorsements | `testimonial` |
| 14. Messaging & Direct Communication | 14. Messaging & Direct Communication | `message_thread`, `message`, `user_block` |
| 15. Subscriptions & Notifications | 15. Subscriptions & Notifications | `user_subscription`, `notification_settings`, `notification` |
| 16. Karma, Badges & Reputation | 16. Karma, Badges & Reputation | `karma_ledger`, `badge_definition`, `user_badge` |
| 17. Files & Media | 17. Files & Media | `file` |
| 18. Search, Discovery & Feeds | 18. Search, Discovery & Feeds | `issue`, `policy`, `post`, `candidate_profile`, `voting_organization` |
| 19. Semantic Search & Embeddings (pgvector) | 19. Semantic Search & Embeddings (pgvector) | `embedding` (pgvector, same schema) |
| 20. Journalist & Press Tools | 20. Journalist & Press Tools | `user`, `voting_record`, `post`, `issue` |
| 21. Administration, Moderation & Audit | 21. Administration, Moderation & Audit | `audit_log`, `moderation_action`, `report`, `import_run` |
| 22. Platform-Wide Non-Functional Requirements | 22. Platform-Wide Non-Functional Requirements | `_sqlx_migrations`, `background_job` |

> **Schema note (pinned):** every object in the right-hand column lives in the
> single unified PostgreSQL schema. The `embedding` table uses the `pgvector`
> extension in that same database — there is no separate vector store.

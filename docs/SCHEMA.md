# Vote Social — Unified SQL Schema

This document is the authoritative **database schema** definition for the Vote
Social backend. It is derived from [`../FEATURES.md`](../FEATURES.md) (the
USER-perspective feature list) and [`API.md`](API.md) (the HTTP surface), and it
is implemented as versioned SQL migrations under
[`../backend/migrations/`](../backend/migrations/).

## Pinned decision: one unified schema for SQL and pgvector

> **Vote Social uses a SINGLE UNIFIED PostgreSQL schema.** All relational data
> **and** all vector embeddings live in one PostgreSQL database, in the `public`
> schema, under one linear migration lineage. The `pgvector` extension is
> enabled in that same database (migration `0001`), and the `embedding` table
> (migration `0017`) stores vectors alongside the relational rows they describe.
> **There is no second database and no separate vector store.**

This decision is deliberate and was confirmed by prior human feedback:

- **One connection, one transaction boundary.** A post and its embedding can be
  written in the same transaction, so a vector can never point at content that
  was rolled back.
- **One backup / restore / migration story.** `pg_dump`, `sqlx migrate run`, and
  point-in-time recovery cover relational and vector data together.
- **One authorization model.** Boundary scoping for semantic search is a plain
  SQL `JOIN` against `boundary` / `user_boundary`, not a cross-store lookup.
- **One source of truth for aggregates.** The same persisted counters back both
  in-app views and public widgets (feature 22).

The `db` service in [`../docker-compose.yml`](../docker-compose.yml) uses the
`pgvector/pgvector:pg16` image, which ships the `vector` extension, so
`CREATE EXTENSION vector` works with no custom image build.

## How the schema is organized

The migrations are split by feature domain so each file has a single
responsibility and the lineage stays readable. They must be applied in order.

| Migration | Feature section(s) | Primary objects |
| --- | --- | --- |
| `0001_extensions_and_enums.sql` | 19, 22 | `vector`/`pgcrypto` extensions, shared enums |
| `0002_identity_account_session.sql` | 1 | `user`, `user_credential`, `oauth_identity`, `session`, `audit_log` |
| `0003_profile.sql` | 2 | `user_profile` |
| `0004_verification_and_claims.sql` | 3 | `verification`, `geolocation_check`, `domain_verification`, `promotion_request` |
| `0005_civic_geography.sql` | 4 | `postal_zone`, `boundary`, `user_boundary`, `polling_subdivision`, `polling_station` |
| `0006_elections_and_calendar.sql` | 5 | `election_cycle`, `election_race`, `civic_event`, `election_result` |
| `0007_candidates_and_organizations.sql` | 3, 6, 7 | `candidate_profile`, `voting_organization`, `entity_admin`, `entity_claim`, `org_endorsement`, `voter_guide` |
| `0008_issues_and_policies.sql` | 8, 9 | `issue`, `issue_vote`, `policy`, `policy_stance` |
| `0009_posts_and_forum.sql` | 10 | `post`, `post_vote`, `report`, `moderation_action` |
| `0010_pledges.sql` | 11 | `voter_pledge`, `org_pledge` |
| `0011_lawn_signs_and_volunteering.sql` | 12 | `lawn_sign_request`, `volunteer_shift`, `volunteer_rsvp` |
| `0012_testimonials.sql` | 13 | `testimonial` |
| `0013_messaging.sql` | 14 | `message_thread`, `message`, `user_block` |
| `0014_subscriptions_and_notifications.sql` | 15 | `user_subscription`, `notification_settings`, `notification` |
| `0015_karma_and_badges.sql` | 16 | `karma_ledger`, `badge_definition`, `user_badge` |
| `0016_files_and_media.sql` | 17 | `file` |
| `0017_embeddings_pgvector.sql` | 19 | `embedding` (pgvector), `embedding_job_progress` |
| `0018_admin_import_and_jobs.sql` | 3a, 21, 22 | `waitlist_signup`, `import_run`, `admin_ownership_rule`, `background_job` |
| `0019_cross_references_and_triggers.sql` | 22 | deferred FKs, `updated_at` triggers |
| `0020_pgvector_search.sql` | 19 | `embedding.content_hash`, tuned HNSW index, `semantic_search()` / `related_content()` functions |

## Conventions

- **Primary keys** — UUIDv4 (`gen_random_uuid()`) for entity tables; natural
  keys where the domain provides one (`postal_zone.postcode`,
  `boundary.url`, `badge_definition.slug`); `BIGINT GENERATED ALWAYS AS IDENTITY`
  for append-only ledgers (`audit_log`, `karma_ledger`).
- **Timestamps** — `TIMESTAMPTZ` in UTC. `created_at` defaults to `now()`;
  `updated_at` is maintained by the `set_updated_at()` trigger (migration
  `0019`).
- **Soft deletes** — user-authored content (`issue`, `policy`, `post`,
  `testimonial`, `file`) carries a nullable `deleted_at` so moderation and the
  press archive (feature 20) can still see it.
- **Append-only tables** — `audit_log` and `karma_ledger` reject `UPDATE` and
  `DELETE` via triggers.
- **Polymorphic owners** — tables that can be attached to a user, a candidate
  profile, or an organization use the `entity_type` enum plus an `entity_id`
  UUID, rather than three nullable FK columns.
- **Counters** — denormalized counters (`candidate_profile.direct_pledge_count`,
  `boundary.pending_user_count`, `voting_organization.subscriber_count`) are
  persisted and kept consistent with their source rows by the API layer.
- **Sparse counters** — `boundary.pending_user_count` is only surfaced when
  `> 0` (feature 3a, feature 4).

## Registration & email verification persistence (feature 1)

The registration and email-verification endpoints in [`API.md`](API.md) §1 are
backed by four tables from migration `0002_identity_account_session.sql`. The
table below is the contract the API layer relies on; the migration is the
authority.

| Table | Column | Type | Constraint / meaning |
| --- | --- | --- | --- |
| `user` | `id` | `UUID` | PK, `gen_random_uuid()` — the stable account id returned as `user_id`. |
| `user` | `email` | `TEXT` | `NOT NULL`, `UNIQUE` (`user_email_unique`), `CHECK (email = lower(email))`, `CHECK (position('@' IN email) > 1)`. The API normalises before insert, so the uniqueness check is case-insensitive in practice. |
| `user` | `email_verified_at` | `TIMESTAMPTZ` | `NULL` until `POST /auth/verify-email` succeeds; then set to the verification instant. This is the persisted verification status. |
| `user` | `deactivated_at` / `suspended_at` | `TIMESTAMPTZ` | `NULL` = active. A non-null value blocks verification (`403`). |
| `user_credential` | `user_id` | `UUID` | PK **and** FK → `user(id)` `ON DELETE CASCADE` — one credential per account. |
| `user_credential` | `password_hash` | `TEXT` | `NOT NULL`. Argon2id PHC string; the plaintext password is never stored. |
| `user_credential` | `password_changed_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT now()`. |
| `email_verification_token` | `id` | `UUID` | PK. |
| `email_verification_token` | `user_id` | `UUID` | FK → `user(id)` `ON DELETE CASCADE`. |
| `email_verification_token` | `token_hash` | `TEXT` | `NOT NULL`, `UNIQUE` (`email_verification_token_hash_unique`). SHA-256 of the plaintext token; the plaintext is only ever in the email. |
| `email_verification_token` | `expires_at` | `TIMESTAMPTZ` | `NOT NULL`. 24 h after issue; a token past this instant is rejected. |
| `email_verification_token` | `consumed_at` | `TIMESTAMPTZ` | `NULL` until redeemed. Non-null = single-use token already spent (also set when a resend invalidates outstanding tokens). |
| `audit_log` | `event_type` | `TEXT` | `user.signup`, `user.email_verified`, `user.email_verification_sent` for this flow. Append-only (trigger-guarded). |

> The full table catalogue (every table in the unified schema) is the
> [table reference](#table-reference) below; this table only expands the columns
> the registration/verification flow depends on.

**Invariants enforced by the schema (not just the API):**

- **One account per email.** `user_email_unique` plus the lower-case `CHECK`
  means a duplicate registration cannot be persisted even under a race; the API
  maps the violation to `409 email_already_registered`.
- **One credential per account.** `user_credential.user_id` is both PK and FK, so
  a second credential row is impossible.
- **Tokens are single-use and expiring.** `consumed_at` records redemption and
  `expires_at` bounds validity; `token_hash` is unique so two tokens can never
  collide. Only the hash is stored, so a database leak does not expose usable
  tokens.
- **Verification is a timestamp, not a boolean.** `user.email_verified_at` is the
  single source of truth for `email_verified` in every API response.
- **Every security event is audited.** `audit_log` is append-only (migration
  `0002` installs `audit_log_no_update`), so signup/verification history cannot
  be rewritten.

## pgvector search layer (feature 19)

The `embedding` table (migration `0017`) stores one vector per
`(source_type, source_id, model_name)` in the **same unified schema**. Migration
`0020` adds the search layer on top of it — still in the same database, with no
separate vector store:

- **`embedding.content_hash`** — a fingerprint of the source text the vector was
  computed from. The re-embed job compares it against the current source text to
  detect stale vectors cheaply (feature 19, bullet 4), instead of diffing full
  text or relying only on `source_revision`.
- **`embedding_vector_hnsw_idx`** — an HNSW index over `vector_cosine_ops` with
  explicit `m = 16` and `ef_construction = 64`, so recall/latency trade-offs are
  documented and reproducible rather than left at library defaults.
- **`semantic_search(query_embedding, source_types, scope_boundary, match_limit)`**
  — cosine-distance nearest-neighbour search over `embedding`, optionally
  filtered by source type and scoped to a single `boundary_url`. Boundary
  scoping is a plain `WHERE` on the same table, which is only possible because
  relational and vector data share one schema (feature 19, bullet 2).
- **`related_content(source_type, source_id, match_limit)`** — reuses a source
  row's own stored embedding to find the nearest *other* content, backing
  `GET /search/related` (feature 19, bullet 3).

Both functions return `(source_type, source_id, model_name, distance)` where
`distance` is cosine distance in `[0, 2]` (lower is closer), matching the
`distance` field in the `SemanticSearchResults` / `RelatedResults` payloads in
[`API.md`](API.md).

The flow below shows how a semantic query stays inside the single unified
database — the query vector, the `embedding` rows, and the `boundary` scoping
all live in the same PostgreSQL instance:

```mermaid
flowchart LR
    Q["GET /search/semantic<br/>q=affordable+housing"] --> E["Embed query text<br/>(text-embedding-3-small)"]
    E --> F["semantic_search(<br/>query_embedding,<br/>source_types,<br/>scope_boundary,<br/>match_limit)"]
    F --> T[("embedding<br/>vector(1536)<br/>HNSW cosine index")]
    T --> S["JOIN / filter on<br/>boundary_url"]
    S --> R["Ranked results<br/>(source_type, source_id, distance)"]

    RC["GET /search/related<br/>type=policy&id=..."] --> RF["related_content(<br/>source_type, source_id,<br/>match_limit)"]
    RF --> T
```

## Entity-relationship diagrams

The diagrams below are split by domain group so each stays readable. They are
rendered from the same tables the migrations create; the `erDiagram` blocks are
the source of truth for the relationships, and the table reference that follows
is the source of truth for the columns.

### 1. Identity, profile, verification & administration

```mermaid
erDiagram
    USER ||--o| USER_CREDENTIAL : "has"
    USER ||--o{ OAUTH_IDENTITY : "links"
    USER ||--o{ SESSION : "opens"
    USER ||--o{ EMAIL_VERIFICATION_TOKEN : "requests"
    USER ||--o{ PASSWORD_RESET_TOKEN : "requests"
    USER ||--o| USER_PROFILE : "has"
    USER ||--o| VERIFICATION : "has"
    USER ||--o{ GEOLOCATION_CHECK : "undergoes"
    USER ||--o{ PROMOTION_REQUEST : "requests"
    USER ||--o{ AUDIT_LOG : "acts_in"
    USER ||--o{ WAITLIST_SIGNUP : "may_become"

    USER {
        uuid id PK
        text email UK
        timestamptz email_verified_at
        timestamptz deactivated_at
        timestamptz suspended_at
        boolean is_platform_admin
    }
    USER_CREDENTIAL {
        uuid user_id PK
        text password_hash
        timestamptz password_changed_at
    }
    EMAIL_VERIFICATION_TOKEN {
        uuid id PK
        uuid user_id FK
        text token_hash UK
        timestamptz expires_at
        timestamptz consumed_at
    }
    USER_PROFILE {
        uuid user_id PK
        text first_name
        text last_name
        text display_name
        text postcode
        text city
        text province
        boolean is_candidate
        boolean is_org_representative
        boolean is_journalist
        visibility visibility
        boolean profile_complete
    }
    VERIFICATION {
        uuid id PK
        uuid user_id FK
        text provider
        verification_state state
        boolean meets_privileged_tier
        timestamptz verified_at
    }
    SESSION {
        uuid id PK
        uuid user_id FK
        text refresh_token_hash UK
        timestamptz revoked_at
        timestamptz expires_at
    }
    AUDIT_LOG {
        bigint id PK
        uuid actor_user_id FK
        text event_type
        text target_type
        uuid target_id
        jsonb metadata
    }
```

### 2. Civic geography, elections & calendar

```mermaid
erDiagram
    POSTAL_ZONE }o--o{ BOUNDARY : "resolves_to"
    USER ||--o{ USER_BOUNDARY : "confirms"
    BOUNDARY ||--o{ USER_BOUNDARY : "has_members"
    BOUNDARY ||--o{ POLLING_SUBDIVISION : "divides_into"
    POLLING_SUBDIVISION ||--o{ POLLING_STATION : "assigned_to"
    ELECTION_CYCLE ||--o{ ELECTION_RACE : "includes"
    BOUNDARY ||--o{ ELECTION_RACE : "hosts"
    ELECTION_RACE ||--o{ CIVIC_EVENT : "schedules"
    ELECTION_RACE ||--o{ ELECTION_RESULT : "records"
    USER ||--o{ RACE_FOLLOW : "follows"

    BOUNDARY {
        text url PK
        text name
        text boundary_set_url
        governance_tier tier
        text external_id
        int pending_user_count
    }
    USER_BOUNDARY {
        uuid user_id PK
        text boundary_url PK
        governance_tier tier
        timestamptz confirmed_at
    }
    ELECTION_CYCLE {
        uuid id PK
        text name UK
        governance_tier level
        date election_date
    }
    ELECTION_RACE {
        uuid id PK
        uuid election_cycle_id FK
        text boundary_url FK
        governance_tier tier
        text district_name
        date election_date
    }
    CIVIC_EVENT {
        uuid id PK
        text title
        timestamptz starts_at
        timestamptz ends_at
        entity_type source_type
        uuid source_id
    }
```

### 3. Candidates, organizations, issues & policies

```mermaid
erDiagram
    ELECTION_RACE ||--o{ CANDIDATE_PROFILE : "contested_by"
    USER ||--o{ CANDIDATE_PROFILE : "claims"
    USER }o--o{ VOTING_ORGANIZATION : "administers_via_entity_admin"
    CANDIDATE_PROFILE ||--o{ CANDIDATE_SURVEY_ANSWER : "answers"
    CANDIDATE_PROFILE ||--o{ VOTING_RECORD : "has"
    CANDIDATE_PROFILE ||--o{ CANDIDATE_MEDIA_CLIP : "has"
    VOTING_ORGANIZATION ||--o{ ORG_ENDORSEMENT : "publishes"
    CANDIDATE_PROFILE ||--o{ ORG_ENDORSEMENT : "receives"
    VOTING_ORGANIZATION ||--o{ VOTER_GUIDE : "publishes"
    USER ||--o{ ISSUE : "authors"
    ISSUE ||--o{ POLICY : "tags"
    ISSUE ||--o{ ISSUE_VOTE : "voted_on"
    POLICY ||--o{ POLICY_STANCE : "has"
    CANDIDATE_PROFILE ||--o{ POLICY_STANCE : "takes"

    CANDIDATE_PROFILE {
        uuid id PK
        uuid election_race_id FK
        uuid claimed_by_user_id FK
        text name
        text platform_summary
        boolean is_claimed
        int direct_pledge_count
        int delegated_org_pledge_count
    }
    VOTING_ORGANIZATION {
        uuid id PK
        text name UK
        text category
        text verified_domain
        int subscriber_count
    }
    ISSUE {
        uuid id PK
        uuid author_user_id FK
        text slug UK
        text title
        int global_popularity_score
        int local_vote_count
        timestamptz last_activity_at
    }
    POLICY {
        uuid id PK
        uuid issue_id FK
        uuid author_user_id FK
        governance_tier governance_tier
        text boundary_url FK
        text title
        text stance
    }
    ENTITY_ADMIN {
        uuid id PK
        uuid user_id FK
        entity_type entity_type
        uuid entity_id
        timestamptz granted_at
        timestamptz revoked_at
    }
```

### 4. Posts, pledges, campaign actions & testimonials

```mermaid
erDiagram
    USER ||--o{ POST : "authors"
    POST ||--o{ POST : "replies_to"
    POST ||--o{ POST_VOTE : "ranked_by"
    USER ||--o{ POST_VOTE : "casts"
    USER ||--o{ VOTER_PLEDGE : "casts"
    ELECTION_RACE ||--o{ VOTER_PLEDGE : "scopes"
    CANDIDATE_PROFILE ||--o{ VOTER_PLEDGE : "receives_direct"
    VOTING_ORGANIZATION ||--o{ VOTER_PLEDGE : "receives_delegated"
    VOTING_ORGANIZATION ||--o{ ORG_PLEDGE : "casts"
    ELECTION_RACE ||--o{ ORG_PLEDGE : "scopes"
    CANDIDATE_PROFILE ||--o{ ORG_PLEDGE : "receives"
    USER ||--o{ LAWN_SIGN_REQUEST : "requests"
    CANDIDATE_PROFILE ||--o{ LAWN_SIGN_REQUEST : "fulfills"
    CANDIDATE_PROFILE ||--o{ VOLUNTEER_SHIFT : "publishes"
    VOLUNTEER_SHIFT ||--o{ VOLUNTEER_RSVP : "has"
    USER ||--o{ TESTIMONIAL : "writes"
    CANDIDATE_PROFILE ||--o{ TESTIMONIAL : "featured_on"

    POST {
        uuid id PK
        uuid author_user_id FK
        uuid parent_post_id FK
        uuid issue_id FK
        uuid policy_id FK
        text boundary_url FK
        text content
        boolean is_official_response
        boolean is_pinned
        int vote_score
    }
    VOTER_PLEDGE {
        uuid id PK
        uuid user_id FK
        uuid election_race_id FK
        uuid candidate_profile_id FK
        uuid organization_id FK
        visibility visibility
        timestamptz withdrawn_at
    }
    ORG_PLEDGE {
        uuid id PK
        uuid organization_id FK
        uuid election_race_id FK
        uuid candidate_profile_id FK
        int passed_through_pledge_count
    }
    TESTIMONIAL {
        uuid id PK
        uuid author_user_id FK
        uuid candidate_profile_id FK
        text body
        boolean is_featured
    }
```

### 5. Messaging, subscriptions, karma, files & embeddings

```mermaid
erDiagram
    USER ||--o{ MESSAGE_THREAD : "initiates"
    MESSAGE_THREAD ||--o{ MESSAGE : "contains"
    MESSAGE_THREAD ||--o{ MESSAGE_THREAD_PARTICIPANT : "has"
    USER ||--o{ USER_BLOCK : "blocks"
    USER ||--o{ USER_SUBSCRIPTION : "follows"
    USER ||--o| NOTIFICATION_SETTINGS : "configures"
    USER ||--o{ NOTIFICATION : "receives"
    USER ||--o{ KARMA_LEDGER : "accrues"
    USER ||--o{ USER_BADGE : "earns"
    BADGE_DEFINITION ||--o{ USER_BADGE : "awarded_as"
    USER ||--o{ FILE : "uploads"
    EMBEDDING }o--|| BOUNDARY : "scoped_to"

    USER_SUBSCRIPTION {
        uuid id PK
        uuid subscriber_user_id FK
        text target_type
        uuid candidate_profile_id FK
        uuid organization_id FK
        uuid election_race_id FK
        uuid issue_id FK
        uuid target_user_id FK
        boolean is_muted
    }
    KARMA_LEDGER {
        bigint id PK
        uuid user_id FK
        int delta
        text reason_code
        text source_entity_type
        uuid source_entity_id
    }
    USER_BADGE {
        uuid id PK
        uuid user_id FK
        text badge_slug FK
        boolean is_featured_on_profile
    }
    FILE {
        uuid id PK
        uuid uploaded_by_user_id FK
        entity_type owner_entity_type
        uuid owner_entity_id
        text file_type
        text mime_type
        text url
    }
    EMBEDDING {
        uuid id PK
        text source_type
        uuid source_id
        text model_name
        int dimensions
        int source_revision
        vector embedding
        text boundary_url FK
    }
```

## Table reference

Every table below lives in the single unified `public` schema. The
`Feature section` column ties each table back to the numbered section of
[`../FEATURES.md`](../FEATURES.md) it satisfies.

| Table | Feature section | Purpose |
| --- | --- | --- |
| `user` | 1 | Account record keyed by a stable UUID; email, verification, suspension, platform-admin flag. |
| `user_credential` | 1 | Hashed password (never plaintext) + last-changed timestamp. |
| `oauth_identity` | 1 | Third-party (Google) identity linked to exactly one account. |
| `email_verification_token` | 1 | Time-limited, single-use email verification tokens. |
| `password_reset_token` | 1 | Single-use, expiring password reset tokens. |
| `session` | 1 | Refresh-token/session state so sessions can be revoked. |
| `audit_log` | 1, 21 | Append-only security + administrative event trail. |
| `user_profile` | 2 | One-to-one profile: names, bio, avatar, location, role flags, visibility, completeness. |
| `verification` | 3 | Account-level identity verification + per-check breakdown + privileged tier. |
| `geolocation_check` | 3 | IP/geolocation corroboration result (no raw IP retained). |
| `domain_verification` | 3 | DNS TXT proof of control for an organization/campaign domain. |
| `promotion_request` | 3 | User → candidate/org admin promotion review. |
| `entity_admin` | 3 | Many-to-many admin relationship with grant/revoke timestamps. |
| `entity_claim` | 3 | Emailed claim request for an unmanaged candidate/org page. |
| `waitlist_signup` | 3a | Stage 1 waitlist entry, multi-step progress, consent, attribution. |
| `postal_zone` | 4 | Normalized Canadian postal code. |
| `boundary` | 4 | OpenNorth boundary (multi-tier) with sparse pending-user counter. |
| `postal_zone_boundary` | 4 | Postal code → boundary resolution (many-to-many). |
| `user_boundary` | 4 | Confirmed boundary membership with tier + confirmation timestamp. |
| `polling_subdivision` | 4 | Polling subdivision within a boundary. |
| `polling_station` | 4 | Station address, coordinates, hours, accessibility, voter-ID guide. |
| `election_cycle` | 5 | Named election cycle (name, level, date). |
| `election_race` | 5 | Contest within a cycle scoped to a boundary + tier. |
| `civic_event` | 5 | Calendar events (election dates, polls, campaign events). |
| `race_follow` | 5 | A user follows a race. |
| `election_result` | 5 | Persisted results + turnout per race. |
| `candidate_profile` | 6 | Candidate in a race; claim state, platform, pledge counters. |
| `candidate_survey_answer` | 6 | Standardized survey answers, one per candidate per question. |
| `voting_record` | 6 | Roll-call voting history linked to motions. |
| `candidate_media_clip` | 6 | Debate/town-hall clips with duration. |
| `voting_organization` | 7 | Organization name, category, verified domain, subscriber count. |
| `org_endorsement` | 7 | Endorsed slate + candidate grades. |
| `voter_guide` | 7 | Organization-published voter guides scoped to boundary/race. |
| `issue` | 8 | Global civic topic with slug, ranking signals, on-behalf-of entity. |
| `issue_vote` | 8 | One vote per user per issue. |
| `policy` | 9 | Jurisdiction-scoped policy tagged to an issue. |
| `policy_stance` | 9 | Per-candidate stance on a policy. |
| `post` | 10 | Forum post/reply with attachments, official flag, pin, moderation. |
| `post_vote` | 10 | One vote per user per post. |
| `report` | 10, 13, 21 | User-submitted report with resolution state. |
| `moderation_action` | 10, 21 | Persisted moderation decision (actor, target, reason). |
| `voter_pledge` | 11 | At most one active pledge per voter per race (candidate XOR org). |
| `org_pledge` | 11 | At most one active org pledge per race + pass-through count. |
| `lawn_sign_request` | 12 | Sign/poster request with address context + status. |
| `lawn_sign_status_event` | 12 | Each status transition of a sign request. |
| `volunteer_shift` | 12 | Published volunteer/canvass shift. |
| `volunteer_rsvp` | 12 | Voter RSVP to a shift (cancellable). |
| `testimonial` | 13 | Voter testimonial with verification basis + featured flag. |
| `message_thread` | 14 | Conversation with a recipient entity. |
| `message_thread_participant` | 14 | Persisted participant list + per-user read state. |
| `message` | 14 | Individual message with optional responding entity. |
| `user_block` | 14 | Block/mute of a user or entity. |
| `message_rate_limit` | 14 | Persisted outbound messaging counters. |
| `user_subscription` | 15 | One subscription per target with a target-type discriminator. |
| `notification_settings` | 15 | Per-user channel + event preferences. |
| `notification` | 15 | Scheduled/queued notification + delivery state. |
| `karma_ledger` | 16 | Append-only karma ledger with reason code + source reference. |
| `badge_definition` | 16 | Badge catalogue (slug, category, threshold, active state). |
| `user_badge` | 16 | Per-user award with featured flag + provenance. |
| `file` | 17 | Uploaded file record with owner entity, type, MIME, URL, validation. |
| `embedding` | 19 | pgvector embedding per (source, model) in the same schema, with `content_hash` for stale-vector detection. |
| `embedding_job_progress` | 19 | Resumable embedding backfill progress. |
| `import_run` | 4, 21 | Provenance + outcome for data imports. |
| `admin_ownership_rule` | 21 | Rules promotion checks are evaluated against. |
| `background_job` | 15, 19, 22 | Persisted job state for retry + observability. |

## Traceability to FEATURES.md and API.md

Each numbered feature section maps to the schema objects that persist its state.
This table mirrors the traceability tables in [`../FEATURES.md`](../FEATURES.md)
and [`API.md`](API.md); `scripts/validate-schema.mjs` asserts that every object
named here exists in the migrations.

| Feature section | Primary schema objects |
| --- | --- |
| 1. Identity, Account & Session | `user`, `user_credential`, `oauth_identity`, `session`, `audit_log` |
| 2. Personal Profile | `user`, `user_profile`, `file` |
| 3. Trust, Verification & Role Promotion | `verification`, `domain_verification`, `entity_admin`, `entity_claim` |
| 3a. Waitlist & Early Access | `waitlist_signup`, `boundary` |
| 4. Civic Geography & Boundary Resolution | `postal_zone`, `boundary`, `user_boundary`, `polling_subdivision`, `polling_station` |
| 5. Elections, Races & Calendar | `election_cycle`, `election_race`, `civic_event`, `election_result` |
| 6. Candidates & Candidate Profiles | `candidate_profile`, `candidate_survey_answer`, `voting_record`, `file` |
| 7. Voting Organizations / Voting Blocks | `voting_organization`, `org_endorsement`, `voter_guide` |
| 8. Issues (Global Scope) | `issue`, `issue_vote` |
| 9. Policies (Jurisdiction-Scoped) | `policy`, `policy_stance` |
| 10. Posts, Threads & Forum | `post`, `post_vote`, `moderation_action` |
| 11. Pledges (Voter & Organization) | `voter_pledge`, `org_pledge` |
| 12. Lawn Signs, Volunteering & Supporter Actions | `lawn_sign_request`, `volunteer_shift`, `volunteer_rsvp` |
| 13. Testimonials & Endorsements | `testimonial` |
| 14. Messaging & Direct Communication | `message_thread`, `message`, `user_block` |
| 15. Subscriptions & Notifications | `user_subscription`, `notification_settings`, `notification` |
| 16. Karma, Badges & Reputation | `karma_ledger`, `badge_definition`, `user_badge` |
| 17. Files & Media | `file` |
| 18. Search, Discovery & Feeds | `issue`, `policy`, `post`, `candidate_profile`, `voting_organization` |
| 19. Semantic Search & Embeddings (pgvector) | `embedding` (pgvector, same schema) |
| 20. Journalist & Press Tools | `user`, `voting_record`, `post`, `issue` |
| 21. Administration, Moderation & Audit | `audit_log`, `moderation_action`, `report`, `import_run` |
| 22. Platform-Wide Non-Functional Requirements | `_sqlx_migrations`, `background_job` |

> **Schema note (pinned):** every object in the right-hand column lives in the
> single unified PostgreSQL schema. The `embedding` table uses the `pgvector`
> extension in that same database — there is no separate vector store.

## Applying the schema

```bash
# Start the unified database (pgvector/pgvector:pg16)
docker compose up -d db

# Apply every migration in order against the single unified schema
docker compose run --rm backend sqlx migrate run
```

`sqlx` records applied migrations in `_sqlx_migrations`, which is the
applied-migration state referenced by feature 22.

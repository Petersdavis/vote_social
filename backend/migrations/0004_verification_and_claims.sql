-- 0004_verification_and_claims.sql
-- ============================================================================
-- Feature section 3 — Trust, Verification & Role Promotion.
--
-- Covers: third-party identity verification, per-check breakdown, geolocation
-- corroboration, candidate/organization claim requests, DNS TXT domain
-- verification, promotion review, and the many-to-many admin relationship.
--
-- NOTE: `entity_admin` and `entity_claim` reference `candidate_profile` and
-- `voting_organization`, which are created in migration 0007. To keep the
-- migration lineage linear and readable, those two tables are created in
-- 0007 (after their targets exist); this migration creates the verification
-- primitives that only depend on `user`.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- verification — account-level identity verification (feature 3, bullet 1).
-- ---------------------------------------------------------------------------
CREATE TABLE verification (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Third-party provider reference (e.g. Stripe Identity session id).
    provider            TEXT NOT NULL,
    provider_reference  TEXT,
    state               verification_state NOT NULL DEFAULT 'unverified',
    -- Per-check breakdown (feature 3, bullet 2): email, identity, geolocation,
    -- domain. Each check carries its own state + timestamp.
    email_check_state       verification_state NOT NULL DEFAULT 'unverified',
    identity_check_state    verification_state NOT NULL DEFAULT 'unverified',
    geolocation_check_state verification_state NOT NULL DEFAULT 'unverified',
    domain_check_state      verification_state NOT NULL DEFAULT 'unverified',
    -- Stricter tier required for candidate/org-admin promotion (feature 3,
    -- bullet 8). Derived from the checks above and persisted for fast checks.
    meets_privileged_tier   BOOLEAN NOT NULL DEFAULT FALSE,
    verified_at         TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT verification_user_unique UNIQUE (user_id)
);

CREATE INDEX verification_state_idx ON verification (state);

-- ---------------------------------------------------------------------------
-- geolocation_check — IP/geolocation corroboration (feature 3, bullet 3).
-- ---------------------------------------------------------------------------
-- Raw IP addresses are NOT stored here; only a coarse observed region and the
-- result, so the check is auditable without retaining PII.
CREATE TABLE geolocation_check (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    result          verification_state NOT NULL DEFAULT 'pending',
    observed_region TEXT,
    observed_country TEXT,
    checked_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX geolocation_check_user_idx ON geolocation_check (user_id);

-- ---------------------------------------------------------------------------
-- domain_verification — DNS TXT proof of control (feature 3, bullet 6).
-- ---------------------------------------------------------------------------
CREATE TABLE domain_verification (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- The domain being proven, e.g. 'example.ca'.
    domain          TEXT NOT NULL,
    -- The expected TXT token the org admin must publish.
    expected_token  TEXT NOT NULL,
    -- The record actually observed during the last check.
    observed_record TEXT,
    result          verification_state NOT NULL DEFAULT 'pending',
    verified_at     TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT domain_verification_domain_unique UNIQUE (domain)
);

-- ---------------------------------------------------------------------------
-- promotion_request — user -> candidate admin / org admin promotion review.
-- ---------------------------------------------------------------------------
-- The target entity is named by (target_type, target_id); the FK to the
-- concrete table is enforced in 0007 once those tables exist.
CREATE TABLE promotion_request (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    requester_user_id UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    target_type     entity_type NOT NULL,
    target_id       UUID NOT NULL,
    -- Evidence supplied by the requester (claim link, article URL, etc.).
    evidence        JSONB NOT NULL DEFAULT '{}'::jsonb,
    decision        review_decision NOT NULL DEFAULT 'pending',
    -- Reviewer (PLATFORM ADMIN) and reason (feature 3, bullet 7).
    reviewed_by     UUID REFERENCES "user"(id) ON DELETE SET NULL,
    reviewed_at     TIMESTAMPTZ,
    reason          TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT promotion_request_target_type CHECK (target_type IN ('candidate_profile', 'voting_organization'))
);

CREATE INDEX promotion_request_requester_idx ON promotion_request (requester_user_id);
CREATE INDEX promotion_request_decision_idx ON promotion_request (decision);
CREATE INDEX promotion_request_target_idx ON promotion_request (target_type, target_id);

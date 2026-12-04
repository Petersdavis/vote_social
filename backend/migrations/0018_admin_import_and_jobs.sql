-- 0018_admin_import_and_jobs.sql
-- ============================================================================
-- Feature sections 3a (Waitlist), 21 (Administration, Moderation & Audit) and
-- 22 (Platform-Wide Non-Functional Requirements).
--
-- Covers: waitlist signups, import provenance runs, admin-ownership rules,
-- background job state, and request correlation identifiers.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- waitlist_signup — Stage 1 waitlist entry (feature 3a, bullets 1-4).
-- ---------------------------------------------------------------------------
CREATE TABLE waitlist_signup (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email               TEXT NOT NULL,
    -- Acquisition source for demand measurement (feature 3a, bullet 1).
    acquisition_source  TEXT,
    -- Analytics identifiers for attribution (feature 3a, bullet 5).
    analytics_id        TEXT,
    -- Multi-step progress so a partial signup can be resumed (feature 3a, bullet 2).
    step                TEXT NOT NULL DEFAULT 'email', -- email | credentials | profile | complete
    -- Launch/election-cycle announcement consent, separate from the signup
    -- record (feature 3a, bullet 4).
    announcement_opt_in BOOLEAN NOT NULL DEFAULT FALSE,
    -- Optional link to the account created from this signup.
    user_id             UUID REFERENCES "user"(id) ON DELETE SET NULL,
    -- Optional election-set (boundary) the signup belongs to, for the sparse
    -- per-set counter (feature 3a, bullet 3).
    boundary_url        TEXT REFERENCES boundary(url) ON DELETE SET NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT waitlist_signup_email_unique UNIQUE (email),
    CONSTRAINT waitlist_signup_step CHECK (step IN ('email', 'credentials', 'profile', 'complete'))
);

CREATE INDEX waitlist_signup_boundary_idx ON waitlist_signup (boundary_url);
CREATE INDEX waitlist_signup_created_at_idx ON waitlist_signup (created_at);

-- ---------------------------------------------------------------------------
-- import_run — provenance for data imports (feature 4, bullet 10; feature 21,
-- bullets 3, 6, 8).
-- ---------------------------------------------------------------------------
CREATE TABLE import_run (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- What was imported: 'boundaries' | 'postal_codes' | 'polling' |
    -- 'candidates' | 'organizations' | 'election_cycles'.
    import_type     TEXT NOT NULL,
    source          TEXT NOT NULL,
    state           TEXT NOT NULL DEFAULT 'pending', -- pending | running | completed | failed
    -- Per-record provenance summary + outcome.
    records_processed INTEGER NOT NULL DEFAULT 0,
    records_failed    INTEGER NOT NULL DEFAULT 0,
    error_message   TEXT,
    started_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at     TIMESTAMPTZ,
    CONSTRAINT import_run_state CHECK (state IN ('pending', 'running', 'completed', 'failed'))
);

CREATE INDEX import_run_type_idx ON import_run (import_type);
CREATE INDEX import_run_state_idx ON import_run (state);

-- ---------------------------------------------------------------------------
-- admin_ownership_rule — rules promotion checks are evaluated against
-- (feature 21, bullet 7).
-- ---------------------------------------------------------------------------
CREATE TABLE admin_ownership_rule (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    entity_type     entity_type NOT NULL,
    -- Human-readable rule name + machine-evaluable definition.
    name            TEXT NOT NULL,
    definition      JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_active       BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT admin_ownership_rule_entity_type CHECK (
        entity_type IN ('candidate_profile', 'voting_organization')
    )
);

-- ---------------------------------------------------------------------------
-- background_job — persisted job state for retry + observability
-- (feature 15, bullet 9; feature 19, bullet 5; feature 22, bullet 5).
-- ---------------------------------------------------------------------------
CREATE TABLE background_job (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    job_type        TEXT NOT NULL,          -- 'import' | 'embedding' | 'notification' | 'moderation'
    payload         JSONB NOT NULL DEFAULT '{}'::jsonb,
    state           TEXT NOT NULL DEFAULT 'queued', -- queued | running | succeeded | failed | dead
    attempts        INTEGER NOT NULL DEFAULT 0,
    max_attempts    INTEGER NOT NULL DEFAULT 5,
    last_error      TEXT,
    -- Correlation identifier so a user action can be traced end to end
    -- (feature 22, bullet 6).
    correlation_id  UUID,
    run_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    started_at      TIMESTAMPTZ,
    finished_at     TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT background_job_state CHECK (
        state IN ('queued', 'running', 'succeeded', 'failed', 'dead')
    ),
    CONSTRAINT background_job_attempts_non_negative CHECK (attempts >= 0)
);

CREATE INDEX background_job_state_idx ON background_job (state, run_at);
CREATE INDEX background_job_correlation_idx ON background_job (correlation_id);

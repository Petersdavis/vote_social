-- 0007_candidates_and_organizations.sql
-- ============================================================================
-- Feature sections 6 (Candidates) and 7 (Voting Organizations), plus the
-- entity-admin / entity-claim tables deferred from 0004 because they need
-- `candidate_profile` and `voting_organization` to exist first.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- candidate_profile — a candidate in a race (feature 6).
-- ---------------------------------------------------------------------------
CREATE TABLE candidate_profile (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    election_race_id        UUID NOT NULL REFERENCES election_race(id) ON DELETE CASCADE,
    -- Nullable: an unmanaged page has no admin user (feature 3, bullet 10).
    claimed_by_user_id      UUID REFERENCES "user"(id) ON DELETE SET NULL,
    name                    TEXT NOT NULL,
    tagline                 TEXT,
    platform_summary        TEXT,
    bio                     TEXT,
    -- DNS-verified campaign domain (feature 3, bullet 6).
    verified_domain         TEXT,
    -- Claim state (feature 6, bullet 10).
    is_claimed              BOOLEAN NOT NULL DEFAULT FALSE,
    -- Denormalized pledge counters (feature 11, bullets 8 & 10).
    direct_pledge_count     INTEGER NOT NULL DEFAULT 0,
    delegated_org_pledge_count INTEGER NOT NULL DEFAULT 0,
    -- Import provenance (feature 21, bullet 6).
    source                  TEXT,
    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT candidate_profile_pledge_counts_non_negative CHECK (
        direct_pledge_count >= 0 AND delegated_org_pledge_count >= 0
    )
);

CREATE INDEX candidate_profile_race_idx ON candidate_profile (election_race_id);
CREATE INDEX candidate_profile_claimed_by_idx ON candidate_profile (claimed_by_user_id);

-- ---------------------------------------------------------------------------
-- candidate_survey_answer — standardized survey answers (feature 6, bullet 6).
-- ---------------------------------------------------------------------------
CREATE TABLE candidate_survey_answer (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    question_key        TEXT NOT NULL,
    question_text       TEXT NOT NULL,
    answer              TEXT NOT NULL,
    answered_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- One answer per candidate per question, reusable across surfaces.
    CONSTRAINT candidate_survey_answer_unique UNIQUE (candidate_profile_id, question_key)
);

-- ---------------------------------------------------------------------------
-- voting_record — roll-call voting history (feature 6, bullet 8).
-- ---------------------------------------------------------------------------
CREATE TABLE voting_record (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    motion              TEXT NOT NULL,
    motion_date         DATE,
    vote                TEXT NOT NULL,      -- 'yea' | 'nay' | 'abstain' | ...
    source              TEXT,
    -- Immutable timestamp for the press archive (feature 20, bullet 5).
    recorded_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX voting_record_candidate_idx ON voting_record (candidate_profile_id);

-- ---------------------------------------------------------------------------
-- candidate_media_clip — bite-sized debate/town-hall clips (feature 6, bullet 11).
-- ---------------------------------------------------------------------------
CREATE TABLE candidate_media_clip (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    title               TEXT NOT NULL,
    media_url           TEXT NOT NULL,
    duration_seconds    INTEGER,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT candidate_media_clip_duration_non_negative CHECK (
        duration_seconds IS NULL OR duration_seconds >= 0
    )
);

CREATE INDEX candidate_media_clip_candidate_idx ON candidate_media_clip (candidate_profile_id);

-- ---------------------------------------------------------------------------
-- voting_organization — a voting block / organization (feature 7).
-- ---------------------------------------------------------------------------
CREATE TABLE voting_organization (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name                TEXT NOT NULL,
    category            TEXT,
    -- DNS TXT verified domain (feature 3, bullet 6; feature 7, bullet 1).
    verified_domain     TEXT,
    -- Pinned official announcement (feature 7, bullet 3).
    pinned_announcement TEXT,
    subscriber_count    INTEGER NOT NULL DEFAULT 0,
    -- Import provenance (feature 21, bullet 8).
    source              TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT voting_organization_name_unique UNIQUE (name),
    CONSTRAINT voting_organization_subscriber_count_non_negative CHECK (subscriber_count >= 0)
);

CREATE INDEX voting_organization_category_idx ON voting_organization (category);

-- ---------------------------------------------------------------------------
-- entity_admin — many-to-many admin relationship (feature 3, bullet 9).
-- ---------------------------------------------------------------------------
-- A user administers a candidate profile or an organization. Grant/revoke
-- timestamps are persisted; a revoked grant is retained for audit.
CREATE TABLE entity_admin (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    entity_type     entity_type NOT NULL,
    entity_id       UUID NOT NULL,
    granted_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    revoked_at      TIMESTAMPTZ,
    CONSTRAINT entity_admin_entity_type CHECK (entity_type IN ('candidate_profile', 'voting_organization'))
);

-- At most one *active* admin grant per (user, entity).
CREATE UNIQUE INDEX entity_admin_active_unique
    ON entity_admin (user_id, entity_type, entity_id)
    WHERE revoked_at IS NULL;
CREATE INDEX entity_admin_entity_idx ON entity_admin (entity_type, entity_id);

-- ---------------------------------------------------------------------------
-- entity_claim — emailed claim request for an unmanaged page (feature 3, bullets 4-5).
-- ---------------------------------------------------------------------------
CREATE TABLE entity_claim (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    claimant_user_id UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    entity_type     entity_type NOT NULL,
    entity_id       UUID NOT NULL,
    -- Evidence supplied with the claim (article URL, domain, etc.).
    evidence        JSONB NOT NULL DEFAULT '{}'::jsonb,
    state           review_decision NOT NULL DEFAULT 'pending',
    reviewed_by     UUID REFERENCES "user"(id) ON DELETE SET NULL,
    reviewed_at     TIMESTAMPTZ,
    reason          TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT entity_claim_entity_type CHECK (entity_type IN ('candidate_profile', 'voting_organization'))
);

CREATE INDEX entity_claim_claimant_idx ON entity_claim (claimant_user_id);
CREATE INDEX entity_claim_entity_idx ON entity_claim (entity_type, entity_id);
CREATE INDEX entity_claim_state_idx ON entity_claim (state);

-- ---------------------------------------------------------------------------
-- org_endorsement — endorsed slate + candidate grades (feature 7, bullet 4).
-- ---------------------------------------------------------------------------
CREATE TABLE org_endorsement (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id     UUID NOT NULL REFERENCES voting_organization(id) ON DELETE CASCADE,
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    election_race_id    UUID NOT NULL REFERENCES election_race(id) ON DELETE CASCADE,
    grade               TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT org_endorsement_unique UNIQUE (organization_id, candidate_profile_id, election_race_id)
);

CREATE INDEX org_endorsement_org_idx ON org_endorsement (organization_id);
CREATE INDEX org_endorsement_candidate_idx ON org_endorsement (candidate_profile_id);

-- ---------------------------------------------------------------------------
-- voter_guide — organization-published voter guides (feature 7, bullet 9).
-- ---------------------------------------------------------------------------
CREATE TABLE voter_guide (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id UUID NOT NULL REFERENCES voting_organization(id) ON DELETE CASCADE,
    title           TEXT NOT NULL,
    content         TEXT,
    -- Scope: boundary and/or race the guide applies to.
    boundary_url    TEXT REFERENCES boundary(url) ON DELETE SET NULL,
    election_race_id UUID REFERENCES election_race(id) ON DELETE SET NULL,
    published_at    TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX voter_guide_org_idx ON voter_guide (organization_id);
CREATE INDEX voter_guide_boundary_idx ON voter_guide (boundary_url);

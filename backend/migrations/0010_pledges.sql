-- 0010_pledges.sql
-- ============================================================================
-- Feature section 11 — Pledges (Voter & Organization).
--
-- Two-tier pledge mechanics: a voter pledges directly to a candidate OR
-- delegates to an organization (mutually exclusive per race); an organization
-- pledges to a candidate and passes through the voter pledges it holds.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- voter_pledge — at most one pledge per voter per race (feature 11, bullets 1-4).
-- ---------------------------------------------------------------------------
CREATE TABLE voter_pledge (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    election_race_id    UUID NOT NULL REFERENCES election_race(id) ON DELETE CASCADE,
    -- Exactly one of candidate_profile_id / organization_id is set (XOR).
    candidate_profile_id UUID REFERENCES candidate_profile(id) ON DELETE CASCADE,
    organization_id     UUID REFERENCES voting_organization(id) ON DELETE CASCADE,
    -- Public vs anonymous (feature 11, bullet 3).
    visibility          visibility NOT NULL DEFAULT 'public',
    -- Current state + history (feature 11, bullet 4).
    withdrawn_at        TIMESTAMPTZ,
    pledged_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- At most one *active* pledge per voter per race.
    CONSTRAINT voter_pledge_target_xor CHECK (
        (candidate_profile_id IS NOT NULL) <> (organization_id IS NOT NULL)
    )
);

CREATE UNIQUE INDEX voter_pledge_active_unique
    ON voter_pledge (user_id, election_race_id)
    WHERE withdrawn_at IS NULL;
CREATE INDEX voter_pledge_race_idx ON voter_pledge (election_race_id);
CREATE INDEX voter_pledge_candidate_idx ON voter_pledge (candidate_profile_id);
CREATE INDEX voter_pledge_organization_idx ON voter_pledge (organization_id);

-- ---------------------------------------------------------------------------
-- org_pledge — at most one organization pledge per race (feature 11, bullet 5).
-- ---------------------------------------------------------------------------
CREATE TABLE org_pledge (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id     UUID NOT NULL REFERENCES voting_organization(id) ON DELETE CASCADE,
    election_race_id    UUID NOT NULL REFERENCES election_race(id) ON DELETE CASCADE,
    -- Organizations can only pledge to candidates.
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    -- Pass-through count of voter pledges held by the org in this race
    -- (feature 11, bullet 6).
    passed_through_pledge_count INTEGER NOT NULL DEFAULT 0,
    withdrawn_at        TIMESTAMPTZ,
    pledged_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT org_pledge_passed_through_non_negative CHECK (passed_through_pledge_count >= 0)
);

CREATE UNIQUE INDEX org_pledge_active_unique
    ON org_pledge (organization_id, election_race_id)
    WHERE withdrawn_at IS NULL;
CREATE INDEX org_pledge_race_idx ON org_pledge (election_race_id);
CREATE INDEX org_pledge_candidate_idx ON org_pledge (candidate_profile_id);

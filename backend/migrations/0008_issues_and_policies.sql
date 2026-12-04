-- 0008_issues_and_policies.sql
-- ============================================================================
-- Feature sections 8 (Issues — global scope) and 9 (Policies — jurisdiction
-- scoped).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- issue — a global civic topic (feature 8).
-- ---------------------------------------------------------------------------
CREATE TABLE issue (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- Authoring user (directly or as an admin of the on-behalf-of entity).
    author_user_id          UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- On-behalf-of entity (feature 8, bullet 4). Nullable.
    candidate_profile_id    UUID REFERENCES candidate_profile(id) ON DELETE SET NULL,
    organization_id         UUID REFERENCES voting_organization(id) ON DELETE SET NULL,
    slug                    TEXT NOT NULL,
    title                   TEXT NOT NULL,
    summary                 TEXT,
    -- Ranking signals (feature 8, bullets 2, 6, 10).
    global_popularity_score INTEGER NOT NULL DEFAULT 0,
    local_vote_count        INTEGER NOT NULL DEFAULT 0,
    last_activity_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- Soft-delete state so authored content can be retained for audit.
    deleted_at              TIMESTAMPTZ,
    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT issue_slug_unique UNIQUE (slug),
    CONSTRAINT issue_on_behalf_of_exclusive CHECK (
        candidate_profile_id IS NULL OR organization_id IS NULL
    )
);

CREATE INDEX issue_author_idx ON issue (author_user_id);
CREATE INDEX issue_last_activity_idx ON issue (last_activity_at DESC);
CREATE INDEX issue_popularity_idx ON issue (global_popularity_score DESC);
-- Full-text search over title + summary (feature 8, bullet 7).
CREATE INDEX issue_search_idx ON issue
    USING GIN (to_tsvector('english', coalesce(title, '') || ' ' || coalesce(summary, '')));

-- ---------------------------------------------------------------------------
-- issue_vote — one vote per user per issue (feature 8, bullet 5).
-- ---------------------------------------------------------------------------
CREATE TABLE issue_vote (
    issue_id        UUID NOT NULL REFERENCES issue(id) ON DELETE CASCADE,
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- +1 upvote, -1 downvote.
    value           SMALLINT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (issue_id, user_id),
    CONSTRAINT issue_vote_value CHECK (value IN (-1, 1))
);

CREATE INDEX issue_vote_user_idx ON issue_vote (user_id);

-- ---------------------------------------------------------------------------
-- policy — a jurisdiction-scoped policy tagged to a parent issue (feature 9).
-- ---------------------------------------------------------------------------
CREATE TABLE policy (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    issue_id                UUID NOT NULL REFERENCES issue(id) ON DELETE CASCADE,
    author_user_id          UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    candidate_profile_id    UUID REFERENCES candidate_profile(id) ON DELETE SET NULL,
    organization_id         UUID REFERENCES voting_organization(id) ON DELETE SET NULL,
    governance_tier         governance_tier NOT NULL,
    -- Boundary scope (feature 9, bullet 2).
    boundary_url            TEXT REFERENCES boundary(url) ON DELETE SET NULL,
    -- Optional link to the race that debates it (feature 9, bullet 7).
    election_race_id        UUID REFERENCES election_race(id) ON DELETE SET NULL,
    code                    TEXT,
    title                   TEXT NOT NULL,
    summary                 TEXT,
    -- Optional stance/position metadata on the policy itself (feature 9, bullet 8).
    stance                  TEXT,
    deleted_at              TIMESTAMPTZ,
    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT policy_on_behalf_of_exclusive CHECK (
        candidate_profile_id IS NULL OR organization_id IS NULL
    )
);

CREATE INDEX policy_issue_idx ON policy (issue_id);
CREATE INDEX policy_author_idx ON policy (author_user_id);
CREATE INDEX policy_boundary_idx ON policy (boundary_url);
CREATE INDEX policy_tier_idx ON policy (governance_tier);
CREATE INDEX policy_race_idx ON policy (election_race_id);
CREATE INDEX policy_search_idx ON policy
    USING GIN (to_tsvector('english', coalesce(title, '') || ' ' || coalesce(summary, '')));

-- ---------------------------------------------------------------------------
-- policy_stance — per-candidate stance on a policy (feature 9, bullet 5).
-- ---------------------------------------------------------------------------
CREATE TABLE policy_stance (
    policy_id           UUID NOT NULL REFERENCES policy(id) ON DELETE CASCADE,
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    -- Normalized stance value so candidates can be compared side by side.
    stance              TEXT NOT NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (policy_id, candidate_profile_id)
);

CREATE INDEX policy_stance_candidate_idx ON policy_stance (candidate_profile_id);

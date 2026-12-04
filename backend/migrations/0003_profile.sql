-- 0003_profile.sql
-- ============================================================================
-- Feature section 2 — Personal Profile (CRUD).
--
-- One-to-one profile record with the account, plus the role flags, home
-- location, visibility preference, and profile-completeness indicator.
-- ============================================================================

CREATE TABLE user_profile (
    user_id             UUID PRIMARY KEY REFERENCES "user"(id) ON DELETE CASCADE,
    first_name          TEXT,
    last_name           TEXT,
    display_name        TEXT,
    bio                 TEXT,
    avatar_url          TEXT,
    -- Home location, normalized by the API layer (feature 2, bullet 5).
    postcode            TEXT,
    city                TEXT,
    province            TEXT,
    -- Contact preferences (email opt-in, etc.) as a flexible JSON object.
    contact_preferences JSONB NOT NULL DEFAULT '{}'::jsonb,
    -- Role flags + supporting detail (feature 2, bullet 6).
    is_candidate        BOOLEAN NOT NULL DEFAULT FALSE,
    candidate_election  TEXT,
    is_org_representative BOOLEAN NOT NULL DEFAULT FALSE,
    organization_name   TEXT,
    is_journalist       BOOLEAN NOT NULL DEFAULT FALSE,
    published_article_url TEXT,
    -- Profile/activity visibility preference (feature 2, bullet 10).
    visibility          visibility NOT NULL DEFAULT 'public',
    -- Computed + persisted completeness indicator (feature 2, bullet 7).
    profile_complete    BOOLEAN NOT NULL DEFAULT FALSE,
    -- Distinguishes "cleared" from "never set" for optional attributes
    -- (feature 2, bullet 4): the set of attribute names the user explicitly
    -- cleared.
    cleared_attributes  TEXT[] NOT NULL DEFAULT '{}',
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX user_profile_postcode_idx ON user_profile (postcode);
CREATE INDEX user_profile_visibility_idx ON user_profile (visibility);

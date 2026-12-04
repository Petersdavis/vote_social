-- 0015_karma_and_badges.sql
-- ============================================================================
-- Feature section 16 — Karma, Badges & Reputation.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- karma_ledger — append-only ledger of every karma delta (feature 16, bullets
-- 1-2, 8).
-- ---------------------------------------------------------------------------
CREATE TABLE karma_ledger (
    id                  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id             UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Positive or negative points.
    delta               INTEGER NOT NULL,
    -- Stable reason code, e.g. 'post_upvoted' | 'official_reply' |
    -- 'pledge_cast' | 'verified_profile'.
    reason_code         TEXT NOT NULL,
    -- Source reference (feature 16, bullet 8).
    source_entity_type  TEXT,               -- 'post' | 'post_vote' | 'voter_pledge' | 'system'
    source_entity_id    UUID,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX karma_ledger_user_idx ON karma_ledger (user_id, created_at DESC);
CREATE INDEX karma_ledger_source_idx ON karma_ledger (source_entity_type, source_entity_id);

-- Append-only guard: karma history is never rewritten.
CREATE OR REPLACE FUNCTION karma_ledger_reject_mutation() RETURNS trigger AS $$
BEGIN
    RAISE EXCEPTION 'karma_ledger is append-only';
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER karma_ledger_no_update
    BEFORE UPDATE OR DELETE ON karma_ledger
    FOR EACH ROW EXECUTE FUNCTION karma_ledger_reject_mutation();

-- ---------------------------------------------------------------------------
-- badge_definition — badge catalogue, separate from per-user awards
-- (feature 16, bullets 3, 6-7).
-- ---------------------------------------------------------------------------
CREATE TABLE badge_definition (
    slug            TEXT PRIMARY KEY,
    title           TEXT NOT NULL,
    description     TEXT,
    category        TEXT NOT NULL,          -- participation | reputation | verification | milestone
    -- Auto-award threshold (nullable for manually awarded badges).
    karma_threshold INTEGER,
    icon_url        TEXT,
    -- Active state; retiring a badge does not delete historical awards.
    is_active       BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- user_badge — per-user award (feature 16, bullets 3-5).
-- ---------------------------------------------------------------------------
CREATE TABLE user_badge (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    badge_slug          TEXT NOT NULL REFERENCES badge_definition(slug) ON DELETE RESTRICT,
    -- Featured selection on the profile (feature 16, bullet 4).
    is_featured_on_profile BOOLEAN NOT NULL DEFAULT FALSE,
    -- Provenance of the award (feature 3, bullet 11; feature 16, bullet 5).
    provenance          JSONB NOT NULL DEFAULT '{}'::jsonb,
    awarded_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- A badge is awarded at most once per user (feature 16, bullet 5).
    CONSTRAINT user_badge_unique UNIQUE (user_id, badge_slug)
);

CREATE INDEX user_badge_user_idx ON user_badge (user_id);

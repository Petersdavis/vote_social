-- 0009_posts_and_forum.sql
-- ============================================================================
-- Feature section 10 — Posts, Threads & Forum.
--
-- Covers: posts attached to issues/policies/candidates/organizations/boundaries,
-- threaded replies, votes, official responses, pinning, reports, and
-- moderation actions.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- post — a forum post or reply (feature 10).
-- ---------------------------------------------------------------------------
CREATE TABLE post (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    author_user_id          UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Thread reply link (feature 10, bullet 2).
    parent_post_id          UUID REFERENCES post(id) ON DELETE CASCADE,
    -- Attachment references (feature 10, bullet 1). All nullable.
    issue_id                UUID REFERENCES issue(id) ON DELETE SET NULL,
    policy_id               UUID REFERENCES policy(id) ON DELETE SET NULL,
    candidate_profile_id    UUID REFERENCES candidate_profile(id) ON DELETE SET NULL,
    organization_id         UUID REFERENCES voting_organization(id) ON DELETE SET NULL,
    -- Auto-assigned boundary (feature 10, bullets 7 & 15).
    boundary_url            TEXT REFERENCES boundary(url) ON DELETE SET NULL,
    title                   TEXT,
    content                 TEXT NOT NULL,
    -- Official response flag + responding entity (feature 10, bullet 8).
    is_official_response    BOOLEAN NOT NULL DEFAULT FALSE,
    official_entity_type    entity_type,
    official_entity_id      UUID,
    -- Pinned state per forum (feature 10, bullet 9).
    is_pinned               BOOLEAN NOT NULL DEFAULT FALSE,
    -- Ranking signals (feature 10, bullets 3 & 13).
    vote_score              INTEGER NOT NULL DEFAULT 0,
    recent_activity_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- Soft-delete + moderation state (feature 10, bullets 4 & 11).
    deleted_at              TIMESTAMPTZ,
    -- Automated moderation verdict + score (feature 10, bullet 12).
    moderation_verdict      TEXT,
    moderation_score        NUMERIC(5, 4),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT post_official_entity_pair CHECK (
        (official_entity_type IS NULL AND official_entity_id IS NULL)
        OR (official_entity_type IS NOT NULL AND official_entity_id IS NOT NULL)
    )
);

CREATE INDEX post_author_idx ON post (author_user_id);
CREATE INDEX post_parent_idx ON post (parent_post_id);
CREATE INDEX post_issue_idx ON post (issue_id);
CREATE INDEX post_policy_idx ON post (policy_id);
CREATE INDEX post_candidate_idx ON post (candidate_profile_id);
CREATE INDEX post_organization_idx ON post (organization_id);
CREATE INDEX post_boundary_idx ON post (boundary_url);
CREATE INDEX post_recent_activity_idx ON post (recent_activity_at DESC);
CREATE INDEX post_vote_score_idx ON post (vote_score DESC);
CREATE INDEX post_search_idx ON post
    USING GIN (to_tsvector('english', coalesce(title, '') || ' ' || coalesce(content, '')));

-- ---------------------------------------------------------------------------
-- post_vote — one vote per user per post (feature 10, bullet 5).
-- ---------------------------------------------------------------------------
CREATE TABLE post_vote (
    post_id         UUID NOT NULL REFERENCES post(id) ON DELETE CASCADE,
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    value           SMALLINT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (post_id, user_id),
    CONSTRAINT post_vote_value CHECK (value IN (-1, 1))
);

CREATE INDEX post_vote_user_idx ON post_vote (user_id);

-- ---------------------------------------------------------------------------
-- report — user-submitted report of a post/testimonial (feature 10, bullet 10;
-- feature 13, bullet 6; feature 21, bullet 2).
-- ---------------------------------------------------------------------------
CREATE TABLE report (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_user_id UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    target_type     TEXT NOT NULL,          -- 'post' | 'testimonial' | 'user' | ...
    target_id       UUID NOT NULL,
    reason          TEXT NOT NULL,
    state           review_decision NOT NULL DEFAULT 'pending',
    resolved_by     UUID REFERENCES "user"(id) ON DELETE SET NULL,
    resolved_at     TIMESTAMPTZ,
    resolution_note TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX report_target_idx ON report (target_type, target_id);
CREATE INDEX report_state_idx ON report (state);

-- ---------------------------------------------------------------------------
-- moderation_action — persisted moderation decisions (feature 10, bullet 11;
-- feature 21, bullet 1).
-- ---------------------------------------------------------------------------
CREATE TABLE moderation_action (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_user_id   UUID REFERENCES "user"(id) ON DELETE SET NULL,
    target_type     TEXT NOT NULL,          -- 'post' | 'testimonial' | 'user' | ...
    target_id       UUID NOT NULL,
    action          TEXT NOT NULL,          -- 'hide' | 'restore' | 'remove' | ...
    reason          TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX moderation_action_target_idx ON moderation_action (target_type, target_id);
CREATE INDEX moderation_action_actor_idx ON moderation_action (actor_user_id);

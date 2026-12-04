-- 0012_testimonials.sql
-- ============================================================================
-- Feature section 13 — Testimonials & Endorsements.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- testimonial — a voter's testimonial for a candidate (feature 13).
-- ---------------------------------------------------------------------------
CREATE TABLE testimonial (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    author_user_id      UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    body                TEXT NOT NULL,
    -- Verification basis: the boundary membership that made the author a
    -- verified constituent (feature 13, bullet 4).
    verification_boundary_url TEXT REFERENCES boundary(url) ON DELETE SET NULL,
    -- Featured selection on the candidate profile (feature 13, bullet 5).
    is_featured         BOOLEAN NOT NULL DEFAULT FALSE,
    -- Soft-delete so moderation/audit remain possible.
    deleted_at          TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX testimonial_candidate_idx ON testimonial (candidate_profile_id);
CREATE INDEX testimonial_author_idx ON testimonial (author_user_id);
CREATE INDEX testimonial_featured_idx ON testimonial (candidate_profile_id) WHERE is_featured;

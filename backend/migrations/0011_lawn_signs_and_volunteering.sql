-- 0011_lawn_signs_and_volunteering.sql
-- ============================================================================
-- Feature section 12 — Lawn Signs, Volunteering & Supporter Actions.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- lawn_sign_request — a voter requests a sign/poster from a candidate
-- (feature 12, bullets 1-3).
-- ---------------------------------------------------------------------------
CREATE TABLE lawn_sign_request (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    voter_user_id       UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    -- Verified address context (feature 12, bullet 1). Street is persisted
    -- separately so requests can be grouped/sorted by street (bullet 3).
    street              TEXT,
    city                TEXT,
    postcode            TEXT,
    status              TEXT NOT NULL DEFAULT 'queued',  -- queued | delivered | declined
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT lawn_sign_request_status CHECK (status IN ('queued', 'delivered', 'declined'))
);

CREATE INDEX lawn_sign_request_candidate_idx ON lawn_sign_request (candidate_profile_id);
CREATE INDEX lawn_sign_request_voter_idx ON lawn_sign_request (voter_user_id);
CREATE INDEX lawn_sign_request_street_idx ON lawn_sign_request (candidate_profile_id, street);

-- ---------------------------------------------------------------------------
-- lawn_sign_status_event — each status transition (feature 12, bullet 2).
-- ---------------------------------------------------------------------------
CREATE TABLE lawn_sign_status_event (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    lawn_sign_request_id UUID NOT NULL REFERENCES lawn_sign_request(id) ON DELETE CASCADE,
    status              TEXT NOT NULL,
    changed_by          UUID REFERENCES "user"(id) ON DELETE SET NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT lawn_sign_status_event_status CHECK (status IN ('queued', 'delivered', 'declined'))
);

CREATE INDEX lawn_sign_status_event_request_idx ON lawn_sign_status_event (lawn_sign_request_id);

-- ---------------------------------------------------------------------------
-- volunteer_shift — a published volunteer/canvass shift (feature 12, bullet 7).
-- ---------------------------------------------------------------------------
CREATE TABLE volunteer_shift (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    candidate_profile_id UUID NOT NULL REFERENCES candidate_profile(id) ON DELETE CASCADE,
    title               TEXT NOT NULL,
    starts_at           TIMESTAMPTZ NOT NULL,
    ends_at             TIMESTAMPTZ,
    location            TEXT,
    capacity            INTEGER,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT volunteer_shift_time_order CHECK (ends_at IS NULL OR ends_at >= starts_at),
    CONSTRAINT volunteer_shift_capacity_non_negative CHECK (capacity IS NULL OR capacity >= 0)
);

CREATE INDEX volunteer_shift_candidate_idx ON volunteer_shift (candidate_profile_id);
CREATE INDEX volunteer_shift_starts_at_idx ON volunteer_shift (starts_at);

-- ---------------------------------------------------------------------------
-- volunteer_rsvp — a voter RSVPs to a shift (feature 12, bullets 4-6).
-- ---------------------------------------------------------------------------
CREATE TABLE volunteer_rsvp (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    volunteer_shift_id  UUID NOT NULL REFERENCES volunteer_shift(id) ON DELETE CASCADE,
    voter_user_id       UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    cancelled_at        TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT volunteer_rsvp_unique UNIQUE (volunteer_shift_id, voter_user_id)
);

CREATE INDEX volunteer_rsvp_shift_idx ON volunteer_rsvp (volunteer_shift_id);
CREATE INDEX volunteer_rsvp_voter_idx ON volunteer_rsvp (voter_user_id);

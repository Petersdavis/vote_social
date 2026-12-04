-- 0005_civic_geography.sql
-- ============================================================================
-- Feature section 4 — Civic Geography & Boundary Resolution.
--
-- Covers: postal zones, OpenNorth boundaries (multi-tier), confirmed user
-- boundary memberships, polling subdivisions/stations, and import provenance.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- postal_zone — a Canadian postal code and its resolved boundary links.
-- ---------------------------------------------------------------------------
CREATE TABLE postal_zone (
    -- Normalized postal code (e.g. 'M5V2T6'), the natural key.
    postcode        TEXT PRIMARY KEY,
    city            TEXT,
    province        TEXT,
    -- Import provenance (feature 4, bullet 10).
    source          TEXT,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT postal_zone_postcode_shape CHECK (postcode ~ '^[A-Z][0-9][A-Z][0-9][A-Z][0-9]$')
);

-- ---------------------------------------------------------------------------
-- boundary — a political boundary from the OpenNorth Represent API.
-- ---------------------------------------------------------------------------
CREATE TABLE boundary (
    -- OpenNorth canonical URL is the stable primary key, e.g.
    -- '/boundaries/federal-electoral-districts/35061/'.
    url                 TEXT PRIMARY KEY,
    name                TEXT NOT NULL,
    -- The boundary set (tier) this boundary belongs to.
    boundary_set_url    TEXT NOT NULL,
    boundary_set_name   TEXT NOT NULL,
    tier                governance_tier NOT NULL,
    -- Stable external identifier from OpenNorth (nullable when absent).
    external_id         TEXT,
    -- Sparse waitlist/registration counter, only surfaced when > 0
    -- (feature 3a bullet 3, feature 4 bullet 5).
    pending_user_count  INTEGER NOT NULL DEFAULT 0,
    -- Import provenance + last-updated timestamp (feature 4, bullet 10).
    source              TEXT,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT boundary_pending_user_count_non_negative CHECK (pending_user_count >= 0)
);

CREATE INDEX boundary_tier_idx ON boundary (tier);
CREATE INDEX boundary_boundary_set_idx ON boundary (boundary_set_url);
CREATE UNIQUE INDEX boundary_external_id_idx ON boundary (external_id) WHERE external_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- postal_zone_boundary — many-to-many: a postal code resolves to N boundaries.
-- ---------------------------------------------------------------------------
CREATE TABLE postal_zone_boundary (
    postcode        TEXT NOT NULL REFERENCES postal_zone(postcode) ON DELETE CASCADE,
    boundary_url    TEXT NOT NULL REFERENCES boundary(url) ON DELETE CASCADE,
    PRIMARY KEY (postcode, boundary_url)
);

CREATE INDEX postal_zone_boundary_boundary_idx ON postal_zone_boundary (boundary_url);

-- ---------------------------------------------------------------------------
-- user_boundary — confirmed boundary membership (feature 4, bullets 2-3).
-- ---------------------------------------------------------------------------
CREATE TABLE user_boundary (
    user_id             UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    boundary_url        TEXT NOT NULL REFERENCES boundary(url) ON DELETE CASCADE,
    -- Denormalized for fast tier/set lookup.
    boundary_set_url    TEXT NOT NULL,
    tier                governance_tier NOT NULL,
    confirmed_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, boundary_url)
);

CREATE INDEX user_boundary_boundary_idx ON user_boundary (boundary_url);
CREATE INDEX user_boundary_tier_idx ON user_boundary (user_id, tier);

-- ---------------------------------------------------------------------------
-- polling_subdivision — a subdivision within a boundary.
-- ---------------------------------------------------------------------------
CREATE TABLE polling_subdivision (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    boundary_url    TEXT NOT NULL REFERENCES boundary(url) ON DELETE CASCADE,
    name            TEXT NOT NULL,
    external_id     TEXT,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX polling_subdivision_boundary_idx ON polling_subdivision (boundary_url);

-- ---------------------------------------------------------------------------
-- polling_station — the station assigned to a subdivision (feature 4, bullet 7).
-- ---------------------------------------------------------------------------
CREATE TABLE polling_station (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    subdivision_id      UUID NOT NULL REFERENCES polling_subdivision(id) ON DELETE CASCADE,
    name                TEXT NOT NULL,
    address             TEXT,
    -- Coordinates for the interactive map (feature 4, bullet 8).
    latitude            DOUBLE PRECISION,
    longitude           DOUBLE PRECISION,
    hours               TEXT,
    accessibility_notes TEXT,
    -- Accepted-ID guidance surfaced per election cycle (feature 4, bullet 8).
    voter_id_guide      TEXT,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT polling_station_coords CHECK (
        (latitude IS NULL AND longitude IS NULL)
        OR (latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180)
    )
);

CREATE INDEX polling_station_subdivision_idx ON polling_station (subdivision_id);

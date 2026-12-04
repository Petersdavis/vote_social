-- 0006_elections_and_calendar.sql
-- ============================================================================
-- Feature section 5 — Elections, Races & Calendar.
--
-- Covers: election cycles, races (cycle + boundary + tier), civic events for
-- the personalized calendar, race follows, and persisted election results.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- election_cycle — a named election (e.g. 'Toronto 2026 Municipal').
-- ---------------------------------------------------------------------------
CREATE TABLE election_cycle (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name            TEXT NOT NULL,
    level           governance_tier NOT NULL,
    election_date   DATE NOT NULL,
    -- Import provenance (feature 21, bullet 9).
    source          TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT election_cycle_name_unique UNIQUE (name)
);

CREATE INDEX election_cycle_date_idx ON election_cycle (election_date);

-- ---------------------------------------------------------------------------
-- election_race — a contest within a cycle, scoped to a boundary + tier.
-- ---------------------------------------------------------------------------
CREATE TABLE election_race (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    election_cycle_id   UUID NOT NULL REFERENCES election_cycle(id) ON DELETE CASCADE,
    boundary_url        TEXT NOT NULL REFERENCES boundary(url) ON DELETE CASCADE,
    tier                governance_tier NOT NULL,
    district_name       TEXT NOT NULL,
    election_date       DATE NOT NULL,
    -- Advance-poll window (feature 5, bullet 3).
    advance_poll_start  DATE,
    advance_poll_end    DATE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- One race per (cycle, boundary): a boundary hosts a unique election.
    CONSTRAINT election_race_cycle_boundary_unique UNIQUE (election_cycle_id, boundary_url)
);

CREATE INDEX election_race_cycle_idx ON election_race (election_cycle_id);
CREATE INDEX election_race_boundary_idx ON election_race (boundary_url);
CREATE INDEX election_race_date_idx ON election_race (election_date);

-- ---------------------------------------------------------------------------
-- civic_event — calendar events (election dates, polls, campaign events).
-- ---------------------------------------------------------------------------
CREATE TABLE civic_event (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title           TEXT NOT NULL,
    description     TEXT,
    starts_at       TIMESTAMPTZ NOT NULL,
    ends_at         TIMESTAMPTZ,
    location        TEXT,
    -- Source entity that owns the event (feature 5, bullet 5). Nullable for
    -- global election dates that belong to no single entity.
    source_type     entity_type,
    source_id       UUID,
    -- Optional links so events can be scoped to a race/boundary.
    election_race_id UUID REFERENCES election_race(id) ON DELETE CASCADE,
    boundary_url    TEXT REFERENCES boundary(url) ON DELETE SET NULL,
    visibility      visibility NOT NULL DEFAULT 'public',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT civic_event_time_order CHECK (ends_at IS NULL OR ends_at >= starts_at)
);

CREATE INDEX civic_event_starts_at_idx ON civic_event (starts_at);
CREATE INDEX civic_event_race_idx ON civic_event (election_race_id);
CREATE INDEX civic_event_source_idx ON civic_event (source_type, source_id);

-- ---------------------------------------------------------------------------
-- race_follow — a user follows a race (feature 5, bullet 6).
-- ---------------------------------------------------------------------------
-- NOTE: the general `user_subscription` table (migration 0013) also covers
-- race follows; this dedicated table is kept for the race-specific feed and
-- is kept consistent with `user_subscription` by the API layer.
CREATE TABLE race_follow (
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    election_race_id UUID NOT NULL REFERENCES election_race(id) ON DELETE CASCADE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, election_race_id)
);

CREATE INDEX race_follow_race_idx ON race_follow (election_race_id);

-- ---------------------------------------------------------------------------
-- election_result — persisted results + turnout per race (feature 5, bullet 7).
-- ---------------------------------------------------------------------------
CREATE TABLE election_result (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    election_race_id UUID NOT NULL REFERENCES election_race(id) ON DELETE CASCADE,
    -- Candidate the result belongs to (nullable for aggregate turnout rows).
    candidate_profile_id UUID,
    votes           INTEGER NOT NULL DEFAULT 0,
    vote_share      NUMERIC(5, 4),
    turnout         INTEGER,
    is_winner       BOOLEAN NOT NULL DEFAULT FALSE,
    source          TEXT,
    recorded_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT election_result_votes_non_negative CHECK (votes >= 0)
);

CREATE INDEX election_result_race_idx ON election_result (election_race_id);

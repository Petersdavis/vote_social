-- 0013_messaging.sql
-- ============================================================================
-- Feature section 14 — Messaging & Direct Communication.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- message_thread — a conversation between a user and a recipient entity
-- (feature 14, bullets 1, 2, 8).
-- ---------------------------------------------------------------------------
CREATE TABLE message_thread (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- The initiating user.
    initiator_user_id   UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- The recipient entity (candidate profile or organization) so replies stay
    -- attached to the right page (feature 14, bullet 8).
    recipient_type      entity_type NOT NULL,
    recipient_id        UUID NOT NULL,
    subject             TEXT,
    last_activity_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT message_thread_recipient_type CHECK (recipient_type IN ('candidate_profile', 'voting_organization'))
);

CREATE INDEX message_thread_initiator_idx ON message_thread (initiator_user_id);
CREATE INDEX message_thread_recipient_idx ON message_thread (recipient_type, recipient_id);
CREATE INDEX message_thread_activity_idx ON message_thread (last_activity_at DESC);

-- ---------------------------------------------------------------------------
-- message_thread_participant — persisted participant list used for authz
-- (feature 14, bullet 5).
-- ---------------------------------------------------------------------------
CREATE TABLE message_thread_participant (
    thread_id       UUID NOT NULL REFERENCES message_thread(id) ON DELETE CASCADE,
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Per-user read state (feature 14, bullet 3).
    last_read_at    TIMESTAMPTZ,
    joined_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (thread_id, user_id)
);

CREATE INDEX message_thread_participant_user_idx ON message_thread_participant (user_id);

-- ---------------------------------------------------------------------------
-- message — an individual message in a thread (feature 14, bullets 1, 4).
-- ---------------------------------------------------------------------------
CREATE TABLE message (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    thread_id           UUID NOT NULL REFERENCES message_thread(id) ON DELETE CASCADE,
    sender_user_id      UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Responding entity when a candidate/org admin replies (feature 14, bullet 4).
    sender_entity_type  entity_type,
    sender_entity_id    UUID,
    body                TEXT NOT NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT message_sender_entity_pair CHECK (
        (sender_entity_type IS NULL AND sender_entity_id IS NULL)
        OR (sender_entity_type IS NOT NULL AND sender_entity_id IS NOT NULL)
    )
);

CREATE INDEX message_thread_idx ON message (thread_id, created_at);
CREATE INDEX message_sender_idx ON message (sender_user_id);

-- ---------------------------------------------------------------------------
-- user_block — block/mute another user or entity (feature 14, bullet 6).
-- ---------------------------------------------------------------------------
CREATE TABLE user_block (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    blocker_user_id UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Blocked target: a user or an entity.
    blocked_user_id UUID REFERENCES "user"(id) ON DELETE CASCADE,
    blocked_entity_type entity_type,
    blocked_entity_id   UUID,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT user_block_target_present CHECK (
        blocked_user_id IS NOT NULL
        OR (blocked_entity_type IS NOT NULL AND blocked_entity_id IS NOT NULL)
    )
);

CREATE INDEX user_block_blocker_idx ON user_block (blocker_user_id);
CREATE INDEX user_block_blocked_user_idx ON user_block (blocked_user_id);

-- ---------------------------------------------------------------------------
-- message_rate_limit — persisted outbound counters (feature 14, bullet 7).
-- ---------------------------------------------------------------------------
CREATE TABLE message_rate_limit (
    sender_user_id  UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    window_start    TIMESTAMPTZ NOT NULL,
    message_count   INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (sender_user_id, window_start),
    CONSTRAINT message_rate_limit_count_non_negative CHECK (message_count >= 0)
);

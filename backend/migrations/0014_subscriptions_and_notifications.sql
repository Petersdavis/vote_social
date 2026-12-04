-- 0014_subscriptions_and_notifications.sql
-- ============================================================================
-- Feature section 15 — Subscriptions & Notifications.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- user_subscription — one subscription record per target with a target-type
-- discriminator (feature 15, bullets 1-3, 10-11).
-- ---------------------------------------------------------------------------
CREATE TABLE user_subscription (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    subscriber_user_id  UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Target discriminator: candidate | organization | election_race | issue | user.
    target_type         TEXT NOT NULL,
    -- Exactly one of the target columns is set, matching target_type.
    candidate_profile_id UUID REFERENCES candidate_profile(id) ON DELETE CASCADE,
    organization_id     UUID REFERENCES voting_organization(id) ON DELETE CASCADE,
    election_race_id    UUID REFERENCES election_race(id) ON DELETE CASCADE,
    issue_id            UUID REFERENCES issue(id) ON DELETE CASCADE,
    target_user_id      UUID REFERENCES "user"(id) ON DELETE CASCADE,
    -- Mute flag persisted separately from the subscription (feature 15, bullet 3).
    is_muted            BOOLEAN NOT NULL DEFAULT FALSE,
    -- Opt-in to candidate/org broadcasts (feature 15, bullet 7).
    broadcast_opt_in    BOOLEAN NOT NULL DEFAULT FALSE,
    subscribed_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT user_subscription_target_type CHECK (
        target_type IN ('candidate', 'organization', 'election_race', 'issue', 'user')
    )
);

-- At most one subscription per (subscriber, target).
CREATE UNIQUE INDEX user_subscription_candidate_unique
    ON user_subscription (subscriber_user_id, candidate_profile_id)
    WHERE candidate_profile_id IS NOT NULL;
CREATE UNIQUE INDEX user_subscription_organization_unique
    ON user_subscription (subscriber_user_id, organization_id)
    WHERE organization_id IS NOT NULL;
CREATE UNIQUE INDEX user_subscription_race_unique
    ON user_subscription (subscriber_user_id, election_race_id)
    WHERE election_race_id IS NOT NULL;
CREATE UNIQUE INDEX user_subscription_issue_unique
    ON user_subscription (subscriber_user_id, issue_id)
    WHERE issue_id IS NOT NULL;
CREATE UNIQUE INDEX user_subscription_user_unique
    ON user_subscription (subscriber_user_id, target_user_id)
    WHERE target_user_id IS NOT NULL;

CREATE INDEX user_subscription_subscriber_idx ON user_subscription (subscriber_user_id);

-- ---------------------------------------------------------------------------
-- notification_settings — per-user channel + event preferences (feature 15,
-- bullets 4-5).
-- ---------------------------------------------------------------------------
CREATE TABLE notification_settings (
    user_id             UUID PRIMARY KEY REFERENCES "user"(id) ON DELETE CASCADE,
    -- e.g. { "email": true, "push": false, "in_app": true, "digest_frequency": "daily" }
    channel_preferences JSONB NOT NULL DEFAULT '{}'::jsonb,
    -- e.g. { "replies": true, "race_updates": true, "pledge_shifts": false, "badges": true }
    event_subscriptions JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- notification — scheduled/queued notifications + delivery state (feature 15,
-- bullets 6, 8).
-- ---------------------------------------------------------------------------
CREATE TABLE notification (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    event_type      TEXT NOT NULL,
    title           TEXT NOT NULL,
    body            TEXT,
    -- Source entity that triggered the notification.
    source_type     entity_type,
    source_id       UUID,
    channel         TEXT NOT NULL DEFAULT 'in_app',  -- email | push | in_app
    scheduled_for   TIMESTAMPTZ,
    -- Delivery state for retry + audit (feature 15, bullet 8).
    delivery_state  TEXT NOT NULL DEFAULT 'pending', -- pending | sent | failed
    delivered_at    TIMESTAMPTZ,
    read_at         TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT notification_channel CHECK (channel IN ('email', 'push', 'in_app')),
    CONSTRAINT notification_delivery_state CHECK (delivery_state IN ('pending', 'sent', 'failed'))
);

CREATE INDEX notification_user_idx ON notification (user_id, created_at DESC);
CREATE INDEX notification_pending_idx ON notification (delivery_state) WHERE delivery_state = 'pending';

-- 0002_identity_account_session.sql
-- ============================================================================
-- Feature section 1 — Identity, Account & Session.
--
-- Covers: account registration (email + password), Google OAuth linking,
-- email verification, password reset, sessions/refresh tokens, account
-- deactivation, admin suspension, and the security audit trail.
--
-- All tables live in the single unified schema (see 0001).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- user — the account record. One row per person.
-- ---------------------------------------------------------------------------
CREATE TABLE "user" (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- Email is the login identifier; stored lower-cased by the API layer.
    email               TEXT NOT NULL,
    -- Email verification state + timestamp (feature 1, bullet 3).
    email_verified_at   TIMESTAMPTZ,
    -- Account lifecycle. `deactivated_at` is set when the user deletes their
    -- own account; `suspended_at`/`suspension_reason` are set by a PLATFORM
    -- ADMIN. Both are nullable so "active" is the default.
    deactivated_at      TIMESTAMPTZ,
    suspended_at        TIMESTAMPTZ,
    suspension_reason   TEXT,
    suspended_by        UUID REFERENCES "user"(id) ON DELETE SET NULL,
    -- Platform role. Only `platform_admin` may hit `/admin/*` endpoints.
    is_platform_admin   BOOLEAN NOT NULL DEFAULT FALSE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT user_email_unique UNIQUE (email),
    CONSTRAINT user_email_lowercase CHECK (email = lower(email)),
    CONSTRAINT user_email_shape CHECK (position('@' IN email) > 1)
);

CREATE INDEX user_created_at_idx ON "user" (created_at);

-- ---------------------------------------------------------------------------
-- user_credential — hashed password. Never stores plaintext.
-- ---------------------------------------------------------------------------
CREATE TABLE user_credential (
    user_id         UUID PRIMARY KEY REFERENCES "user"(id) ON DELETE CASCADE,
    -- Argon2id / bcrypt hash produced by the API layer.
    password_hash   TEXT NOT NULL,
    -- When the password was last changed (feature 1, bullet 4).
    password_changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- oauth_identity — third-party provider identity linked to exactly one user.
-- ---------------------------------------------------------------------------
CREATE TABLE oauth_identity (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    provider        TEXT NOT NULL,          -- e.g. 'google'
    provider_subject TEXT NOT NULL,         -- provider's stable subject id
    email           TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- A provider identity maps to exactly one account, and a user has at most
    -- one identity per provider (feature 1, bullet 2).
    CONSTRAINT oauth_identity_provider_subject_unique UNIQUE (provider, provider_subject),
    CONSTRAINT oauth_identity_user_provider_unique UNIQUE (user_id, provider)
);

CREATE INDEX oauth_identity_user_idx ON oauth_identity (user_id);

-- ---------------------------------------------------------------------------
-- email_verification_token — time-limited, single-use email verification.
-- ---------------------------------------------------------------------------
CREATE TABLE email_verification_token (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    token_hash  TEXT NOT NULL,
    expires_at  TIMESTAMPTZ NOT NULL,
    consumed_at TIMESTAMPTZ,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT email_verification_token_hash_unique UNIQUE (token_hash)
);

CREATE INDEX email_verification_token_user_idx ON email_verification_token (user_id);

-- ---------------------------------------------------------------------------
-- password_reset_token — single-use, expiring reset tokens.
-- ---------------------------------------------------------------------------
CREATE TABLE password_reset_token (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    token_hash  TEXT NOT NULL,
    expires_at  TIMESTAMPTZ NOT NULL,
    consumed_at TIMESTAMPTZ,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT password_reset_token_hash_unique UNIQUE (token_hash)
);

CREATE INDEX password_reset_token_user_idx ON password_reset_token (user_id);

-- ---------------------------------------------------------------------------
-- session — access/refresh session state so sessions can be revoked.
-- ---------------------------------------------------------------------------
CREATE TABLE session (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Hash of the refresh token; the access token is stateless (JWT).
    refresh_token_hash TEXT NOT NULL,
    user_agent      TEXT,
    ip_address      INET,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- Set on logout or explicit revocation; a non-null value means the
    -- session can no longer be used (feature 1, bullet 6).
    revoked_at      TIMESTAMPTZ,
    expires_at      TIMESTAMPTZ NOT NULL,
    CONSTRAINT session_refresh_token_hash_unique UNIQUE (refresh_token_hash)
);

CREATE INDEX session_user_idx ON session (user_id);
CREATE INDEX session_active_idx ON session (user_id) WHERE revoked_at IS NULL;

-- ---------------------------------------------------------------------------
-- audit_log — append-only security/administrative event trail.
-- ---------------------------------------------------------------------------
-- Shared by feature 1 (security events) and feature 21 (privileged admin
-- operations). Rows are never updated or deleted by the application.
CREATE TABLE audit_log (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- Nullable: some events (e.g. failed login for an unknown email) have no
    -- authenticated actor.
    actor_user_id   UUID REFERENCES "user"(id) ON DELETE SET NULL,
    -- Stable machine-readable event code, e.g. 'user.signup', 'user.login',
    -- 'user.email_verified', 'user.password_changed', 'user.suspended',
    -- 'admin.post_removed'.
    event_type      TEXT NOT NULL,
    -- What the event acted on (e.g. 'user', 'post', 'candidate_profile').
    target_type     TEXT,
    target_id       UUID,
    -- Free-form structured detail (reason, before/after, etc.).
    metadata        JSONB NOT NULL DEFAULT '{}'::jsonb,
    -- Source metadata for traceability (feature 1, bullet 10).
    ip_address      INET,
    user_agent      TEXT,
    correlation_id  UUID,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX audit_log_actor_idx ON audit_log (actor_user_id);
CREATE INDEX audit_log_event_type_idx ON audit_log (event_type);
CREATE INDEX audit_log_target_idx ON audit_log (target_type, target_id);
CREATE INDEX audit_log_created_at_idx ON audit_log (created_at);

-- Append-only guard: reject UPDATE/DELETE on audit_log at the database level.
CREATE OR REPLACE FUNCTION audit_log_reject_mutation() RETURNS trigger AS $$
BEGIN
    RAISE EXCEPTION 'audit_log is append-only';
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER audit_log_no_update
    BEFORE UPDATE OR DELETE ON audit_log
    FOR EACH ROW EXECUTE FUNCTION audit_log_reject_mutation();

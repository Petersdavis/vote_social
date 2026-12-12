//! Request/response data structures and persisted records for identity.
//!
//! The request/response shapes mirror the `RegisterRequest`,
//! `VerifyEmailRequest`, and `TokenPair` structures documented in
//! [`docs/API.md`](../../../docs/API.md) §1. The persisted records mirror the
//! `user`, `user_credential`, `email_verification_token`, and `audit_log`
//! tables created by migration `0002_identity_account_session.sql`.

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// `POST /auth/register` request body.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct RegisterRequest {
    /// Login email address. Normalised (trimmed + lower-cased) before storage.
    pub email: String,
    /// Plaintext password. Hashed before storage; never persisted or logged.
    pub password: String,
}

/// `POST /auth/register` response body.
///
/// Registration does not sign the user in: the account must verify its email
/// first, so the response reports the persisted account state rather than a
/// token pair.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct RegisterResponse {
    /// Stable account id (`user.id`).
    pub user_id: Uuid,
    /// Normalised email address the account was created with.
    pub email: String,
    /// Always `false` at registration time; flips to `true` once verified.
    pub email_verified: bool,
    /// RFC 3339 UTC timestamp of account creation.
    pub created_at: DateTime<Utc>,
}

/// `POST /auth/verify-email` request body.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct VerifyEmailRequest {
    /// Opaque, single-use verification token from the verification email.
    pub token: String,
}

/// `POST /auth/verify-email` response body.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct VerifyEmailResponse {
    /// Account whose email was verified.
    pub user_id: Uuid,
    /// Normalised email address that is now verified.
    pub email: String,
    /// Always `true` on success.
    pub email_verified: bool,
    /// RFC 3339 UTC timestamp the verification was persisted at.
    pub verified_at: DateTime<Utc>,
}

/// `POST /auth/verify-email/resend` request body.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct ResendVerificationRequest {
    /// Email address of the account to re-send verification for.
    pub email: String,
}

/// `POST /auth/verify-email/resend` response body.
///
/// The response is deliberately uniform whether or not an unverified account
/// exists, so the endpoint cannot be used to enumerate registered emails.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ResendVerificationResponse {
    /// Always `true`; the caller should check their inbox.
    pub sent: bool,
}

/// A persisted account record (`user` table).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UserAccount {
    /// Stable account id.
    pub id: Uuid,
    /// Normalised (lower-cased) email address.
    pub email: String,
    /// Set once the email address is verified.
    pub email_verified_at: Option<DateTime<Utc>>,
    /// Set when the user deactivates their own account.
    pub deactivated_at: Option<DateTime<Utc>>,
    /// Set when a PLATFORM ADMIN suspends the account.
    pub suspended_at: Option<DateTime<Utc>>,
    /// Account creation timestamp.
    pub created_at: DateTime<Utc>,
}

impl UserAccount {
    /// True when the account's email address has been verified.
    pub fn is_email_verified(&self) -> bool {
        self.email_verified_at.is_some()
    }

    /// True when the account is suspended.
    pub fn is_suspended(&self) -> bool {
        self.suspended_at.is_some()
    }

    /// True when the account is deactivated.
    pub fn is_deactivated(&self) -> bool {
        self.deactivated_at.is_some()
    }
}

/// A persisted email verification token (`email_verification_token` table).
///
/// Only the hash of the token is stored; the plaintext token exists solely in
/// the verification email sent to the user.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EmailVerificationToken {
    /// Token row id.
    pub id: Uuid,
    /// Account the token belongs to.
    pub user_id: Uuid,
    /// SHA-256 hash of the plaintext token.
    pub token_hash: String,
    /// When the token stops being valid.
    pub expires_at: DateTime<Utc>,
    /// Set when the token is consumed; a consumed token cannot be reused.
    pub consumed_at: Option<DateTime<Utc>>,
    /// Token creation timestamp.
    pub created_at: DateTime<Utc>,
}

impl EmailVerificationToken {
    /// True when the token has already been consumed.
    pub fn is_consumed(&self) -> bool {
        self.consumed_at.is_some()
    }

    /// True when the token is past its expiry at `now`.
    pub fn is_expired(&self, now: DateTime<Utc>) -> bool {
        now >= self.expires_at
    }

    /// True when the token can still be redeemed at `now`.
    pub fn is_redeemable(&self, now: DateTime<Utc>) -> bool {
        !self.is_consumed() && !self.is_expired(now)
    }
}

/// A security-relevant event written to the append-only `audit_log` table.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AuditEvent {
    /// Account the event is attributed to, if any.
    pub actor_user_id: Option<Uuid>,
    /// Stable machine-readable event code, e.g. `user.signup`.
    pub event_type: String,
    /// What the event acted on, e.g. `user`.
    pub target_type: Option<String>,
    /// Id of the target record.
    pub target_id: Option<Uuid>,
    /// Structured detail (reason, before/after, etc.).
    pub metadata: serde_json::Value,
    /// Source IP address, when known.
    pub ip_address: Option<String>,
    /// Source user agent, when known.
    pub user_agent: Option<String>,
    /// Correlation id so a user action can be traced end to end.
    pub correlation_id: Option<Uuid>,
}

impl AuditEvent {
    /// Build an audit event for an account-scoped action.
    pub fn for_user(
        actor_user_id: Uuid,
        event_type: impl Into<String>,
        metadata: serde_json::Value,
    ) -> Self {
        Self {
            actor_user_id: Some(actor_user_id),
            event_type: event_type.into(),
            target_type: Some("user".to_string()),
            target_id: Some(actor_user_id),
            metadata,
            ip_address: None,
            user_agent: None,
            correlation_id: None,
        }
    }
}

/// Well-known `audit_log.event_type` codes emitted by this module.
pub mod audit_event_types {
    /// A new account was registered.
    pub const USER_SIGNUP: &str = "user.signup";
    /// An email address was verified.
    pub const USER_EMAIL_VERIFIED: &str = "user.email_verified";
    /// A verification email was (re-)issued.
    pub const USER_EMAIL_VERIFICATION_SENT: &str = "user.email_verification_sent";
}

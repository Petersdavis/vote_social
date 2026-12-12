//! Identity, Account & Session — registration and email verification.
//!
//! This module implements the first slice of feature section 1 in
//! [`FEATURES.md`](../../../FEATURES.md) and the matching endpoints in
//! [`docs/API.md`](../../../docs/API.md) §1:
//!
//! - `POST /auth/register` — register an account with an email address and
//!   password. The SYSTEM persists a unique account record keyed by a stable
//!   user id with a hashed credential (never a plaintext password) and issues a
//!   time-limited, single-use email verification token.
//! - `POST /auth/verify-email` — consume a verification token and persist the
//!   verification status + timestamp on the account.
//! - `POST /auth/verify-email/resend` — re-issue a verification token for an
//!   account that has not yet verified its email.
//!
//! Every security-relevant event (signup, verification, resend) writes an
//! append-only `audit_log` row with actor, timestamp, and source metadata, as
//! required by the last bullet of feature section 1.
//!
//! ## Module layout
//!
//! | Module | Responsibility |
//! | --- | --- |
//! | [`error`] | Domain error type + HTTP mapping to the `ErrorResponse` shape |
//! | [`types`] | Request/response data structures and persisted records |
//! | [`validation`] | Email + password validation rules |
//! | [`password`] | Argon2id password hashing / verification |
//! | [`token`] | Opaque verification-token generation + hashing |
//! | [`email`] | Verification email message construction |
//! | [`store`] | Persistence boundary (`IdentityStore` trait + in-memory impl) |
//! | [`service`] | Registration / verification use cases |
//! | [`handlers`] | Axum handlers + router for the `/auth/*` endpoints |
//!
//! The persistence boundary is a trait so the use cases are unit-testable
//! without a live PostgreSQL instance; the in-memory implementation mirrors the
//! constraints of the `user`, `user_credential`, `email_verification_token`,
//! and `audit_log` tables created by migration `0002`.

pub mod email;
pub mod error;
pub mod handlers;
pub mod password;
pub mod service;
pub mod store;
pub mod token;
pub mod types;
pub mod validation;

pub use error::{IdentityError, IdentityResult};
pub use handlers::{router, IdentityState};
pub use service::IdentityService;
pub use store::{IdentityStore, InMemoryIdentityStore};
pub use types::{
    AuditEvent, EmailVerificationToken, RegisterRequest, RegisterResponse, ResendVerificationRequest,
    ResendVerificationResponse, UserAccount, VerifyEmailRequest, VerifyEmailResponse,
};

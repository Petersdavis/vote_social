//! Domain errors for the identity module and their HTTP mapping.
//!
//! Every error carries a stable, machine-readable `code` that is surfaced in
//! the `ErrorResponse` envelope defined in [`docs/API.md`](../../../docs/API.md)
//! §22:
//!
//! ```jsonc
//! { "error": { "code": "validation_failed", "message": "...", "details": [...] } }
//! ```
//!
//! The mapping from [`IdentityError`] to an HTTP status is centralised in
//! [`IdentityError::status`] so handlers never hand-roll status codes.

use axum::http::StatusCode;
use serde::Serialize;

/// Convenient alias for results produced by the identity module.
pub type IdentityResult<T> = Result<T, IdentityError>;

/// A single field-level validation problem, mirroring `ErrorResponse.details`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct FieldIssue {
    /// Name of the offending request field, e.g. `"email"`.
    pub field: String,
    /// Stable issue code, e.g. `"required"`, `"invalid_format"`, `"too_short"`.
    pub issue: String,
}

impl FieldIssue {
    /// Construct a field issue.
    pub fn new(field: impl Into<String>, issue: impl Into<String>) -> Self {
        Self {
            field: field.into(),
            issue: issue.into(),
        }
    }
}

/// Errors that can be produced by registration and email verification.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum IdentityError {
    /// One or more request fields failed validation.
    #[error("request validation failed")]
    Validation(Vec<FieldIssue>),

    /// The email address is already registered to an account.
    #[error("an account with this email already exists")]
    EmailAlreadyRegistered,

    /// The supplied verification token is unknown, already used, or expired.
    #[error("the verification token is invalid or has expired")]
    InvalidVerificationToken,

    /// The account has already verified its email address.
    #[error("this email address is already verified")]
    EmailAlreadyVerified,

    /// The account is suspended and may not perform this action.
    #[error("this account is suspended")]
    AccountSuspended,

    /// The account has been deactivated and may not perform this action.
    #[error("this account is deactivated")]
    AccountDeactivated,

    /// A persistence-layer failure (database unavailable, etc.).
    #[error("internal storage error: {0}")]
    Storage(String),
}

impl IdentityError {
    /// Stable machine-readable error code surfaced to API clients.
    pub fn code(&self) -> &'static str {
        match self {
            IdentityError::Validation(_) => "validation_failed",
            IdentityError::EmailAlreadyRegistered => "email_already_registered",
            IdentityError::InvalidVerificationToken => "invalid_verification_token",
            IdentityError::EmailAlreadyVerified => "email_already_verified",
            IdentityError::AccountSuspended => "account_suspended",
            IdentityError::AccountDeactivated => "account_deactivated",
            IdentityError::Storage(_) => "internal_error",
        }
    }

    /// HTTP status code that accompanies [`IdentityError::code`].
    pub fn status(&self) -> StatusCode {
        match self {
            IdentityError::Validation(_) => StatusCode::UNPROCESSABLE_ENTITY,
            IdentityError::EmailAlreadyRegistered => StatusCode::CONFLICT,
            IdentityError::InvalidVerificationToken => StatusCode::BAD_REQUEST,
            IdentityError::EmailAlreadyVerified => StatusCode::CONFLICT,
            IdentityError::AccountSuspended | IdentityError::AccountDeactivated => {
                StatusCode::FORBIDDEN
            }
            IdentityError::Storage(_) => StatusCode::INTERNAL_SERVER_ERROR,
        }
    }

    /// Human-readable message for the `ErrorResponse.message` field.
    pub fn message(&self) -> String {
        self.to_string()
    }

    /// Field-level details, empty for non-validation errors.
    pub fn details(&self) -> &[FieldIssue] {
        match self {
            IdentityError::Validation(issues) => issues,
            _ => &[],
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validation_maps_to_422_with_details() {
        let err = IdentityError::Validation(vec![FieldIssue::new("email", "required")]);
        assert_eq!(err.status(), StatusCode::UNPROCESSABLE_ENTITY);
        assert_eq!(err.code(), "validation_failed");
        assert_eq!(err.details().len(), 1);
        assert_eq!(err.details()[0].field, "email");
    }

    #[test]
    fn duplicate_email_maps_to_409() {
        let err = IdentityError::EmailAlreadyRegistered;
        assert_eq!(err.status(), StatusCode::CONFLICT);
        assert_eq!(err.code(), "email_already_registered");
        assert!(err.details().is_empty());
    }

    #[test]
    fn invalid_token_maps_to_400() {
        let err = IdentityError::InvalidVerificationToken;
        assert_eq!(err.status(), StatusCode::BAD_REQUEST);
        assert_eq!(err.code(), "invalid_verification_token");
    }

    #[test]
    fn storage_error_maps_to_500() {
        let err = IdentityError::Storage("boom".into());
        assert_eq!(err.status(), StatusCode::INTERNAL_SERVER_ERROR);
        assert_eq!(err.code(), "internal_error");
    }
}

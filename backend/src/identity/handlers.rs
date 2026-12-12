//! Axum handlers and router for the identity endpoints.
//!
//! Implements the registration and email verification slice of
//! [`docs/API.md`](../../../docs/API.md) §1:
//!
//! | Method | Path | Actor |
//! | --- | --- | --- |
//! | `POST` | `/auth/register` | public |
//! | `POST` | `/auth/verify-email` | public |
//! | `POST` | `/auth/verify-email/resend` | USER |
//!
//! Errors are rendered in the `ErrorResponse` envelope from §22.

use std::sync::Arc;

use axum::extract::State;
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::routing::post;
use axum::Json;
use chrono::Utc;
use serde::Serialize;

use crate::identity::error::{FieldIssue, IdentityError};
use crate::identity::service::IdentityService;
use crate::identity::types::{
    RegisterRequest, RegisterResponse, ResendVerificationRequest, ResendVerificationResponse,
    VerifyEmailRequest, VerifyEmailResponse,
};

/// Shared state for the identity router.
#[derive(Clone)]
pub struct IdentityState {
    service: Arc<IdentityService>,
}

impl IdentityState {
    /// Wrap a service in router state.
    pub fn new(service: IdentityService) -> Self {
        Self {
            service: Arc::new(service),
        }
    }

    /// Borrow the underlying service.
    pub fn service(&self) -> &IdentityService {
        &self.service
    }
}

/// Build the identity router (`/auth/*`).
pub fn router(state: IdentityState) -> axum::Router {
    axum::Router::new()
        .route("/auth/register", post(register))
        .route("/auth/verify-email", post(verify_email))
        .route("/auth/verify-email/resend", post(resend_verification))
        .with_state(state)
}

/// `POST /auth/register` — register with email + password.
pub async fn register(
    State(state): State<IdentityState>,
    Json(request): Json<RegisterRequest>,
) -> Result<(StatusCode, Json<RegisterResponse>), IdentityApiError> {
    let response = state
        .service()
        .register(&request.email, &request.password, Utc::now())
        .await?;
    Ok((StatusCode::CREATED, Json(response)))
}

/// `POST /auth/verify-email` — consume a verification token.
pub async fn verify_email(
    State(state): State<IdentityState>,
    Json(request): Json<VerifyEmailRequest>,
) -> Result<Json<VerifyEmailResponse>, IdentityApiError> {
    let response = state.service().verify_email(&request.token, Utc::now()).await?;
    Ok(Json(response))
}

/// `POST /auth/verify-email/resend` — re-send the verification email.
pub async fn resend_verification(
    State(state): State<IdentityState>,
    Json(request): Json<ResendVerificationRequest>,
) -> Result<Json<ResendVerificationResponse>, IdentityApiError> {
    let response = state
        .service()
        .resend_verification(&request.email, Utc::now())
        .await?;
    Ok(Json(response))
}

/// `ErrorResponse` envelope from `docs/API.md` §22.
#[derive(Debug, Clone, Serialize)]
pub struct ErrorResponse {
    /// The error payload.
    pub error: ErrorBody,
}

/// Body of an [`ErrorResponse`].
#[derive(Debug, Clone, Serialize)]
pub struct ErrorBody {
    /// Stable machine-readable code.
    pub code: String,
    /// Human-readable message.
    pub message: String,
    /// Field-level details (empty for non-validation errors).
    pub details: Vec<FieldIssue>,
}

/// Newtype so [`IdentityError`] can be returned directly from handlers.
#[derive(Debug, Clone)]
pub struct IdentityApiError(pub IdentityError);

impl From<IdentityError> for IdentityApiError {
    fn from(error: IdentityError) -> Self {
        Self(error)
    }
}

impl IntoResponse for IdentityApiError {
    fn into_response(self) -> Response {
        let error = self.0;
        let status = error.status();
        let body = ErrorResponse {
            error: ErrorBody {
                code: error.code().to_string(),
                message: error.message(),
                details: error.details().to_vec(),
            },
        };
        (status, Json(body)).into_response()
    }
}

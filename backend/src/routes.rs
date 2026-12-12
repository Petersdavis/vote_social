//! HTTP routing for the Vote Social API.
//!
//! Only the health/readiness surface exists today; feature routes are added as
//! the API layer is defined from `FEATURES.md`.

use axum::{routing::get, Json, Router};
use serde::Serialize;

/// Build the application router.
pub fn router() -> Router {
    Router::new()
        .route("/health", get(health))
        .route("/ready", get(ready))
}

/// Payload returned by the health endpoint.
#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct HealthResponse {
    /// Always `"ok"` when the process is serving requests.
    pub status: &'static str,
    /// Backend crate version.
    pub version: &'static str,
}

impl HealthResponse {
    /// Construct the canonical healthy response.
    pub fn ok() -> Self {
        Self {
            status: "ok",
            version: crate::VERSION,
        }
    }
}

/// `GET /health` — liveness probe.
pub async fn health() -> Json<HealthResponse> {
    Json(HealthResponse::ok())
}

/// `GET /ready` — readiness probe.
///
/// Reports ready once the process can serve traffic. Database connectivity
/// checks are added when the SQLx pool is wired in.
pub async fn ready() -> Json<HealthResponse> {
    Json(HealthResponse::ok())
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::body::Body;
    use axum::http::{Request, StatusCode};
    use http_body_util::BodyExt;
    use tower::ServiceExt;

    #[tokio::test]
    async fn health_returns_ok() {
        let response = router()
            .oneshot(Request::builder().uri("/health").body(Body::empty()).unwrap())
            .await
            .unwrap();

        assert_eq!(response.status(), StatusCode::OK);

        let body = response.into_body().collect().await.unwrap().to_bytes();
        let json: serde_json::Value = serde_json::from_slice(&body).unwrap();
        assert_eq!(json["status"], "ok");
        assert_eq!(json["version"], crate::VERSION);
    }

    #[tokio::test]
    async fn ready_returns_ok() {
        let response = router()
            .oneshot(Request::builder().uri("/ready").body(Body::empty()).unwrap())
            .await
            .unwrap();

        assert_eq!(response.status(), StatusCode::OK);
    }

    #[tokio::test]
    async fn unknown_route_is_404() {
        let response = router()
            .oneshot(Request::builder().uri("/nope").body(Body::empty()).unwrap())
            .await
            .unwrap();

        assert_eq!(response.status(), StatusCode::NOT_FOUND);
    }
}

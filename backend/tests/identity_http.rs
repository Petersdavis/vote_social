//! End-to-end HTTP tests for the identity endpoints.
//!
//! These drive the real Axum router (health + `/auth/*`) through
//! `tower::ServiceExt::oneshot`, exercising JSON (de)serialisation, status
//! codes, and the `ErrorResponse` envelope exactly as a client would see them.

use std::sync::Arc;

use axum::body::Body;
use axum::http::{Request, StatusCode};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use tower::ServiceExt;

use vote_social_backend::identity::email::RecordingEmailSender;
use vote_social_backend::identity::handlers::{router as identity_router, IdentityState};
use vote_social_backend::identity::service::IdentityService;
use vote_social_backend::identity::store::InMemoryIdentityStore;

const PASSWORD: &str = "s3cret-min-12-chars";

/// Build a router plus the recording email sender so tests can read tokens.
fn app() -> (axum::Router, Arc<RecordingEmailSender>) {
    let store = Arc::new(InMemoryIdentityStore::new());
    let sender = Arc::new(RecordingEmailSender::new());
    let service = IdentityService::with_defaults(store, sender.clone());
    (identity_router(IdentityState::new(service)), sender)
}

async fn post_json(app: &axum::Router, uri: &str, body: Value) -> (StatusCode, Value) {
    let response = app
        .clone()
        .oneshot(
            Request::builder()
                .method("POST")
                .uri(uri)
                .header("content-type", "application/json")
                .body(Body::from(body.to_string()))
                .unwrap(),
        )
        .await
        .unwrap();
    let status = response.status();
    let bytes = response.into_body().collect().await.unwrap().to_bytes();
    let json = if bytes.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap()
    };
    (status, json)
}

#[tokio::test]
async fn register_returns_201_with_account_state() {
    let (app, sender) = app();
    let (status, body) = post_json(
        &app,
        "/auth/register",
        json!({ "email": "Voter@Example.com", "password": PASSWORD }),
    )
    .await;

    assert_eq!(status, StatusCode::CREATED);
    assert_eq!(body["email"], "voter@example.com");
    assert_eq!(body["email_verified"], false);
    assert!(body["user_id"].is_string());
    assert!(body["created_at"].is_string());
    assert_eq!(sender.count(), 1);
}

#[tokio::test]
async fn register_rejects_invalid_payload_with_422() {
    let (app, _sender) = app();
    let (status, body) = post_json(
        &app,
        "/auth/register",
        json!({ "email": "not-an-email", "password": "short" }),
    )
    .await;

    assert_eq!(status, StatusCode::UNPROCESSABLE_ENTITY);
    assert_eq!(body["error"]["code"], "validation_failed");
    let details = body["error"]["details"].as_array().unwrap();
    assert_eq!(details.len(), 2);
}

#[tokio::test]
async fn register_duplicate_email_returns_409() {
    let (app, _sender) = app();
    let payload = json!({ "email": "voter@example.com", "password": PASSWORD });
    let (first, _) = post_json(&app, "/auth/register", payload.clone()).await;
    assert_eq!(first, StatusCode::CREATED);

    let (status, body) = post_json(&app, "/auth/register", payload).await;
    assert_eq!(status, StatusCode::CONFLICT);
    assert_eq!(body["error"]["code"], "email_already_registered");
}

#[tokio::test]
async fn verify_email_flow_succeeds() {
    let (app, sender) = app();
    let (status, _) = post_json(
        &app,
        "/auth/register",
        json!({ "email": "voter@example.com", "password": PASSWORD }),
    )
    .await;
    assert_eq!(status, StatusCode::CREATED);

    let token = sender.last().unwrap().token;
    let (status, body) = post_json(&app, "/auth/verify-email", json!({ "token": token })).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["email"], "voter@example.com");
    assert_eq!(body["email_verified"], true);
    assert!(body["verified_at"].is_string());
}

#[tokio::test]
async fn verify_email_rejects_reused_token() {
    let (app, sender) = app();
    post_json(
        &app,
        "/auth/register",
        json!({ "email": "voter@example.com", "password": PASSWORD }),
    )
    .await;
    let token = sender.last().unwrap().token;

    let (first, _) = post_json(&app, "/auth/verify-email", json!({ "token": token })).await;
    assert_eq!(first, StatusCode::OK);

    let (status, body) = post_json(&app, "/auth/verify-email", json!({ "token": token })).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["code"], "invalid_verification_token");
}

#[tokio::test]
async fn verify_email_rejects_unknown_token() {
    let (app, _sender) = app();
    let (status, body) =
        post_json(&app, "/auth/verify-email", json!({ "token": "evt_nope" })).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["code"], "invalid_verification_token");
}

#[tokio::test]
async fn resend_returns_200_and_issues_new_token() {
    let (app, sender) = app();
    post_json(
        &app,
        "/auth/register",
        json!({ "email": "voter@example.com", "password": PASSWORD }),
    )
    .await;
    let first = sender.last().unwrap().token;

    let (status, body) = post_json(
        &app,
        "/auth/verify-email/resend",
        json!({ "email": "voter@example.com" }),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["sent"], true);
    assert_eq!(sender.count(), 2);
    assert_ne!(first, sender.last().unwrap().token);
}

#[tokio::test]
async fn resend_is_uniform_for_unknown_email() {
    let (app, sender) = app();
    let (status, body) = post_json(
        &app,
        "/auth/verify-email/resend",
        json!({ "email": "nobody@example.com" }),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["sent"], true);
    assert_eq!(sender.count(), 0);
}

#[tokio::test]
async fn malformed_json_is_rejected() {
    let (app, _sender) = app();
    let response = app
        .oneshot(
            Request::builder()
                .method("POST")
                .uri("/auth/register")
                .header("content-type", "application/json")
                .body(Body::from("{ not json"))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::BAD_REQUEST);
}

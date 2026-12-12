//! Registration and email verification use cases.
//!
//! [`IdentityService`] orchestrates validation, password hashing, token
//! issuance, persistence, and audit logging. It depends only on the
//! [`IdentityStore`] and [`EmailSender`] traits, so it is fully unit-testable
//! with the in-memory implementations.

use std::sync::Arc;

use chrono::{DateTime, Duration, Utc};

use crate::identity::email::{build_verification_email, EmailSender};
use crate::identity::error::{IdentityError, IdentityResult};
use crate::identity::password::hash_password_async;
use crate::identity::store::IdentityStore;
use crate::identity::token::{hash_token, issue_token};
use crate::identity::types::{
    audit_event_types, AuditEvent, EmailVerificationToken, RegisterResponse, ResendVerificationResponse,
    UserAccount, VerifyEmailResponse,
};
use crate::identity::validation::validate_registration;

/// Default public application origin used to build verification links.
pub const DEFAULT_APP_BASE_URL: &str = "https://app.votesocial.ca";

/// Registration and email verification service.
#[derive(Clone)]
pub struct IdentityService {
    store: Arc<dyn IdentityStore>,
    email_sender: Arc<dyn EmailSender>,
    app_base_url: String,
    token_ttl: Duration,
}

impl IdentityService {
    /// Build a service from its collaborators.
    pub fn new(
        store: Arc<dyn IdentityStore>,
        email_sender: Arc<dyn EmailSender>,
        app_base_url: impl Into<String>,
        token_ttl: Duration,
    ) -> Self {
        Self {
            store,
            email_sender,
            app_base_url: app_base_url.into(),
            token_ttl,
        }
    }

    /// Build a service with the default verification-link origin and token TTL.
    pub fn with_defaults(store: Arc<dyn IdentityStore>, email_sender: Arc<dyn EmailSender>) -> Self {
        Self::new(
            store,
            email_sender,
            DEFAULT_APP_BASE_URL,
            Duration::hours(crate::identity::token::DEFAULT_TOKEN_TTL_HOURS),
        )
    }

    /// Register an account with an email address and password.
    ///
    /// Steps:
    /// 1. Validate the email and password (collecting all field issues).
    /// 2. Reject an email that is already registered.
    /// 3. Hash the password with Argon2id and persist the account + credential.
    /// 4. Issue a single-use, expiring verification token and email it.
    /// 5. Append a `user.signup` audit event.
    pub async fn register(
        &self,
        email: &str,
        password: &str,
        now: DateTime<Utc>,
    ) -> IdentityResult<RegisterResponse> {
        let normalized = validate_registration(email, password).map_err(IdentityError::Validation)?;

        if self.store.find_user_by_email(&normalized).await?.is_some() {
            return Err(IdentityError::EmailAlreadyRegistered);
        }

        let password_hash = hash_password_async(password.to_string()).await?;
        let account = self
            .store
            .create_user_with_credential(&normalized, &password_hash, now)
            .await?;

        self.issue_and_send_verification(&account, now).await?;

        self.store
            .append_audit_event(AuditEvent::for_user(
                account.id,
                audit_event_types::USER_SIGNUP,
                serde_json::json!({ "email": account.email }),
            ))
            .await?;

        Ok(RegisterResponse {
            user_id: account.id,
            email: account.email,
            email_verified: account.is_email_verified(),
            created_at: account.created_at,
        })
    }

    /// Consume a verification token and persist the verification timestamp.
    ///
    /// The token is single-use: a second redemption of the same token fails
    /// with [`IdentityError::InvalidVerificationToken`], as does an expired or
    /// unknown token.
    pub async fn verify_email(
        &self,
        token: &str,
        now: DateTime<Utc>,
    ) -> IdentityResult<VerifyEmailResponse> {
        let token = token.trim();
        if token.is_empty() {
            return Err(IdentityError::Validation(vec![
                crate::identity::error::FieldIssue::new("token", "required"),
            ]));
        }

        let token_hash = hash_token(token);
        let record = self
            .store
            .find_verification_token_by_hash(&token_hash)
            .await?
            .ok_or(IdentityError::InvalidVerificationToken)?;

        if !record.is_redeemable(now) {
            return Err(IdentityError::InvalidVerificationToken);
        }

        let account = self
            .store
            .find_user_by_id(record.user_id)
            .await?
            .ok_or(IdentityError::InvalidVerificationToken)?;

        if account.is_suspended() {
            return Err(IdentityError::AccountSuspended);
        }
        if account.is_deactivated() {
            return Err(IdentityError::AccountDeactivated);
        }
        if account.is_email_verified() {
            return Err(IdentityError::EmailAlreadyVerified);
        }

        self.store.consume_verification_token(record.id, now).await?;
        let account = self.store.mark_email_verified(account.id, now).await?;

        self.store
            .append_audit_event(AuditEvent::for_user(
                account.id,
                audit_event_types::USER_EMAIL_VERIFIED,
                serde_json::json!({ "email": account.email }),
            ))
            .await?;

        Ok(VerifyEmailResponse {
            user_id: account.id,
            email: account.email,
            email_verified: true,
            verified_at: now,
        })
    }

    /// Re-issue a verification email for an unverified account.
    ///
    /// The response is uniform whether or not an unverified account exists, so
    /// the endpoint cannot be used to enumerate registered emails. Any
    /// outstanding token for the account is invalidated so only the newest link
    /// works.
    pub async fn resend_verification(
        &self,
        email: &str,
        now: DateTime<Utc>,
    ) -> IdentityResult<ResendVerificationResponse> {
        let normalized = crate::identity::validation::normalize_email(email);
        if normalized.is_empty() {
            return Err(IdentityError::Validation(vec![
                crate::identity::error::FieldIssue::new("email", "required"),
            ]));
        }

        let Some(account) = self.store.find_user_by_email(&normalized).await? else {
            return Ok(ResendVerificationResponse { sent: true });
        };

        // Already verified, suspended, or deactivated accounts get no new
        // token, but the response stays uniform.
        if account.is_email_verified() || account.is_suspended() || account.is_deactivated() {
            return Ok(ResendVerificationResponse { sent: true });
        }

        self.store.invalidate_outstanding_tokens(account.id, now).await?;
        self.issue_and_send_verification(&account, now).await?;

        self.store
            .append_audit_event(AuditEvent::for_user(
                account.id,
                audit_event_types::USER_EMAIL_VERIFICATION_SENT,
                serde_json::json!({ "email": account.email, "reason": "resend" }),
            ))
            .await?;

        Ok(ResendVerificationResponse { sent: true })
    }

    /// Mint a verification token, persist it, and email the link.
    async fn issue_and_send_verification(
        &self,
        account: &UserAccount,
        now: DateTime<Utc>,
    ) -> IdentityResult<()> {
        let issued = issue_token(now, self.token_ttl);
        let record = EmailVerificationToken {
            id: uuid::Uuid::new_v4(),
            user_id: account.id,
            token_hash: issued.token_hash,
            expires_at: issued.expires_at,
            consumed_at: None,
            created_at: now,
        };
        self.store.insert_verification_token(record).await?;

        let email = build_verification_email(&account.email, &issued.plaintext, &self.app_base_url);
        self.email_sender.send_verification(email).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::identity::email::RecordingEmailSender;
    use crate::identity::store::{IdentityStore, InMemoryIdentityStore};

    const PASSWORD: &str = "s3cret-min-12-chars";

    fn service() -> (IdentityService, Arc<InMemoryIdentityStore>, Arc<RecordingEmailSender>) {
        let store = Arc::new(InMemoryIdentityStore::new());
        let sender = Arc::new(RecordingEmailSender::new());
        let service = IdentityService::with_defaults(store.clone(), sender.clone());
        (service, store, sender)
    }

    #[tokio::test]
    async fn register_persists_account_and_hashed_credential() {
        let (service, store, sender) = service();
        let now = Utc::now();
        let response = service.register("Voter@Example.com", PASSWORD, now).await.unwrap();

        assert_eq!(response.email, "voter@example.com");
        assert!(!response.email_verified);
        assert_eq!(store.user_count(), 1);

        let hash = store.password_hash_for(response.user_id).unwrap();
        assert_ne!(hash, PASSWORD);
        assert!(hash.starts_with("$argon2"));

        // A verification email was sent with a token.
        assert_eq!(sender.count(), 1);
        let email = sender.last().unwrap();
        assert_eq!(email.to, "voter@example.com");
        assert!(email.token.starts_with("evt_"));
    }

    #[tokio::test]
    async fn register_writes_signup_audit_event() {
        let (service, store, _sender) = service();
        service.register("voter@example.com", PASSWORD, Utc::now()).await.unwrap();
        let events = store.audit_events();
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].event_type, audit_event_types::USER_SIGNUP);
        assert_eq!(events[0].target_type.as_deref(), Some("user"));
    }

    #[tokio::test]
    async fn register_rejects_invalid_input() {
        let (service, store, sender) = service();
        let err = service.register("not-an-email", "short", Utc::now()).await.unwrap_err();
        match err {
            IdentityError::Validation(issues) => assert_eq!(issues.len(), 2),
            other => panic!("expected validation error, got {other:?}"),
        }
        assert_eq!(store.user_count(), 0);
        assert_eq!(sender.count(), 0);
    }

    #[tokio::test]
    async fn register_rejects_duplicate_email() {
        let (service, _store, _sender) = service();
        let now = Utc::now();
        service.register("voter@example.com", PASSWORD, now).await.unwrap();
        let err = service
            .register("VOTER@example.com", PASSWORD, now)
            .await
            .unwrap_err();
        assert_eq!(err, IdentityError::EmailAlreadyRegistered);
    }

    #[tokio::test]
    async fn verify_email_consumes_token_and_persists_timestamp() {
        let (service, store, sender) = service();
        let now = Utc::now();
        let registered = service.register("voter@example.com", PASSWORD, now).await.unwrap();
        let token = sender.last().unwrap().token;

        let verified = service.verify_email(&token, now).await.unwrap();
        assert_eq!(verified.user_id, registered.user_id);
        assert!(verified.email_verified);
        assert_eq!(verified.verified_at, now);

        let account = store.find_user_by_id(registered.user_id).await.unwrap().unwrap();
        assert_eq!(account.email_verified_at, Some(now));

        // A `user.email_verified` audit event was appended.
        let events = store.audit_events();
        assert!(events
            .iter()
            .any(|e| e.event_type == audit_event_types::USER_EMAIL_VERIFIED));
    }

    #[tokio::test]
    async fn verify_email_token_is_single_use() {
        let (service, _store, sender) = service();
        let now = Utc::now();
        service.register("voter@example.com", PASSWORD, now).await.unwrap();
        let token = sender.last().unwrap().token;

        service.verify_email(&token, now).await.unwrap();
        let err = service.verify_email(&token, now).await.unwrap_err();
        assert_eq!(err, IdentityError::InvalidVerificationToken);
    }

    #[tokio::test]
    async fn verify_email_rejects_unknown_token() {
        let (service, _store, _sender) = service();
        let err = service.verify_email("evt_unknown", Utc::now()).await.unwrap_err();
        assert_eq!(err, IdentityError::InvalidVerificationToken);
    }

    #[tokio::test]
    async fn verify_email_rejects_empty_token() {
        let (service, _store, _sender) = service();
        let err = service.verify_email("   ", Utc::now()).await.unwrap_err();
        match err {
            IdentityError::Validation(issues) => assert_eq!(issues[0].field, "token"),
            other => panic!("expected validation error, got {other:?}"),
        }
    }

    #[tokio::test]
    async fn verify_email_rejects_expired_token() {
        let (service, _store, sender) = service();
        let now = Utc::now();
        service.register("voter@example.com", PASSWORD, now).await.unwrap();
        let token = sender.last().unwrap().token;

        let later = now + Duration::hours(crate::identity::token::DEFAULT_TOKEN_TTL_HOURS + 1);
        let err = service.verify_email(&token, later).await.unwrap_err();
        assert_eq!(err, IdentityError::InvalidVerificationToken);
    }

    #[tokio::test]
    async fn verify_email_rejects_second_valid_token_for_verified_account() {
        let (service, store, sender) = service();
        let now = Utc::now();
        let registered = service.register("voter@example.com", PASSWORD, now).await.unwrap();
        let first = sender.last().unwrap().token;
        service.verify_email(&first, now).await.unwrap();

        // Simulate a second, still-valid token for the now-verified account
        // (e.g. one issued before verification completed).
        let issued = crate::identity::token::issue_token(now, Duration::hours(1));
        let record = EmailVerificationToken {
            id: uuid::Uuid::new_v4(),
            user_id: registered.user_id,
            token_hash: issued.token_hash,
            expires_at: issued.expires_at,
            consumed_at: None,
            created_at: now,
        };
        store.insert_verification_token(record).await.unwrap();

        let err = service.verify_email(&issued.plaintext, now).await.unwrap_err();
        assert_eq!(err, IdentityError::EmailAlreadyVerified);
    }

    #[tokio::test]
    async fn resend_issues_new_token_and_invalidates_old() {
        let (service, _store, sender) = service();
        let now = Utc::now();
        service.register("voter@example.com", PASSWORD, now).await.unwrap();
        let first = sender.last().unwrap().token;

        let response = service.resend_verification("voter@example.com", now).await.unwrap();
        assert!(response.sent);
        assert_eq!(sender.count(), 2);
        let second = sender.last().unwrap().token;
        assert_ne!(first, second);

        // The old token no longer works; the new one does.
        assert_eq!(
            service.verify_email(&first, now).await.unwrap_err(),
            IdentityError::InvalidVerificationToken
        );
        service.verify_email(&second, now).await.unwrap();
    }

    #[tokio::test]
    async fn resend_is_uniform_for_unknown_email() {
        let (service, _store, sender) = service();
        let response = service
            .resend_verification("nobody@example.com", Utc::now())
            .await
            .unwrap();
        assert!(response.sent);
        assert_eq!(sender.count(), 0);
    }

    #[tokio::test]
    async fn resend_does_nothing_for_verified_account() {
        let (service, _store, sender) = service();
        let now = Utc::now();
        service.register("voter@example.com", PASSWORD, now).await.unwrap();
        let token = sender.last().unwrap().token;
        service.verify_email(&token, now).await.unwrap();

        let response = service.resend_verification("voter@example.com", now).await.unwrap();
        assert!(response.sent);
        // No new email beyond the original registration email.
        assert_eq!(sender.count(), 1);
    }

    #[tokio::test]
    async fn resend_requires_email() {
        let (service, _store, _sender) = service();
        let err = service.resend_verification("  ", Utc::now()).await.unwrap_err();
        match err {
            IdentityError::Validation(issues) => assert_eq!(issues[0].field, "email"),
            other => panic!("expected validation error, got {other:?}"),
        }
    }
}

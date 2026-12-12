//! Persistence boundary for identity data.
//!
//! [`IdentityStore`] is the seam between the registration/verification use
//! cases and the database. The production implementation will issue SQL against
//! the `user`, `user_credential`, `email_verification_token`, and `audit_log`
//! tables created by migration `0002_identity_account_session.sql`; the
//! [`InMemoryIdentityStore`] here mirrors those tables' constraints so the use
//! cases can be exercised without a live PostgreSQL instance.
//!
//! ## Constraints mirrored from migration `0002`
//!
//! - `user.email` is unique and stored lower-cased.
//! - `user_credential` is one-to-one with `user` and stores only a hash.
//! - `email_verification_token.token_hash` is unique; tokens are single-use
//!   (`consumed_at`) and expiring (`expires_at`).
//! - `audit_log` is append-only.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use async_trait::async_trait;
use chrono::{DateTime, Utc};
use uuid::Uuid;

use crate::identity::error::{IdentityError, IdentityResult};
use crate::identity::types::{AuditEvent, EmailVerificationToken, UserAccount};

/// Persistence operations required by registration and email verification.
#[async_trait]
pub trait IdentityStore: Send + Sync {
    /// Look up an account by its normalised email address.
    async fn find_user_by_email(&self, email: &str) -> IdentityResult<Option<UserAccount>>;

    /// Look up an account by id.
    async fn find_user_by_id(&self, user_id: Uuid) -> IdentityResult<Option<UserAccount>>;

    /// Create an account and its hashed credential atomically.
    ///
    /// Returns [`IdentityError::EmailAlreadyRegistered`] when the email is
    /// already taken (the `user_email_unique` constraint).
    async fn create_user_with_credential(
        &self,
        email: &str,
        password_hash: &str,
        now: DateTime<Utc>,
    ) -> IdentityResult<UserAccount>;

    /// Persist a new email verification token.
    async fn insert_verification_token(
        &self,
        token: EmailVerificationToken,
    ) -> IdentityResult<()>;

    /// Find a verification token by its hash.
    async fn find_verification_token_by_hash(
        &self,
        token_hash: &str,
    ) -> IdentityResult<Option<EmailVerificationToken>>;

    /// Mark a verification token consumed at `now`.
    async fn consume_verification_token(
        &self,
        token_id: Uuid,
        now: DateTime<Utc>,
    ) -> IdentityResult<()>;

    /// Invalidate every outstanding (unconsumed) token for an account.
    ///
    /// Used when re-issuing a token so only the newest link works.
    async fn invalidate_outstanding_tokens(
        &self,
        user_id: Uuid,
        now: DateTime<Utc>,
    ) -> IdentityResult<()>;

    /// Persist the email verification timestamp on the account.
    async fn mark_email_verified(
        &self,
        user_id: Uuid,
        verified_at: DateTime<Utc>,
    ) -> IdentityResult<UserAccount>;

    /// Append an audit-log row.
    async fn append_audit_event(&self, event: AuditEvent) -> IdentityResult<()>;
}

/// In-memory [`IdentityStore`] used by tests and local development.
#[derive(Debug, Clone, Default)]
pub struct InMemoryIdentityStore {
    inner: Arc<Mutex<StoreState>>,
}

#[derive(Debug, Default)]
struct StoreState {
    users: HashMap<Uuid, UserAccount>,
    /// email -> user id, enforcing `user_email_unique`.
    email_index: HashMap<String, Uuid>,
    /// user id -> password hash, enforcing one credential per user.
    credentials: HashMap<Uuid, String>,
    tokens: HashMap<Uuid, EmailVerificationToken>,
    /// token_hash -> token id, enforcing `email_verification_token_hash_unique`.
    token_hash_index: HashMap<String, Uuid>,
    audit_log: Vec<AuditEvent>,
}

impl InMemoryIdentityStore {
    /// Create an empty store.
    pub fn new() -> Self {
        Self::default()
    }

    /// Return the stored password hash for an account (test helper).
    pub fn password_hash_for(&self, user_id: Uuid) -> Option<String> {
        self.inner
            .lock()
            .expect("identity store poisoned")
            .credentials
            .get(&user_id)
            .cloned()
    }

    /// Return every audit event recorded so far (test helper).
    pub fn audit_events(&self) -> Vec<AuditEvent> {
        self.inner.lock().expect("identity store poisoned").audit_log.clone()
    }

    /// Return every verification token recorded so far (test helper).
    pub fn verification_tokens(&self) -> Vec<EmailVerificationToken> {
        self.inner
            .lock()
            .expect("identity store poisoned")
            .tokens
            .values()
            .cloned()
            .collect()
    }

    /// Number of accounts in the store (test helper).
    pub fn user_count(&self) -> usize {
        self.inner.lock().expect("identity store poisoned").users.len()
    }

    fn lock(&self) -> IdentityResult<std::sync::MutexGuard<'_, StoreState>> {
        self.inner
            .lock()
            .map_err(|_| IdentityError::Storage("identity store poisoned".into()))
    }
}

#[async_trait]
impl IdentityStore for InMemoryIdentityStore {
    async fn find_user_by_email(&self, email: &str) -> IdentityResult<Option<UserAccount>> {
        let state = self.lock()?;
        Ok(state
            .email_index
            .get(email)
            .and_then(|id| state.users.get(id))
            .cloned())
    }

    async fn find_user_by_id(&self, user_id: Uuid) -> IdentityResult<Option<UserAccount>> {
        let state = self.lock()?;
        Ok(state.users.get(&user_id).cloned())
    }

    async fn create_user_with_credential(
        &self,
        email: &str,
        password_hash: &str,
        now: DateTime<Utc>,
    ) -> IdentityResult<UserAccount> {
        let mut state = self.lock()?;
        if state.email_index.contains_key(email) {
            return Err(IdentityError::EmailAlreadyRegistered);
        }
        let account = UserAccount {
            id: Uuid::new_v4(),
            email: email.to_string(),
            email_verified_at: None,
            deactivated_at: None,
            suspended_at: None,
            created_at: now,
        };
        state.email_index.insert(email.to_string(), account.id);
        state.credentials.insert(account.id, password_hash.to_string());
        state.users.insert(account.id, account.clone());
        Ok(account)
    }

    async fn insert_verification_token(
        &self,
        token: EmailVerificationToken,
    ) -> IdentityResult<()> {
        let mut state = self.lock()?;
        if state.token_hash_index.contains_key(&token.token_hash) {
            return Err(IdentityError::Storage(
                "duplicate verification token hash".into(),
            ));
        }
        state.token_hash_index.insert(token.token_hash.clone(), token.id);
        state.tokens.insert(token.id, token);
        Ok(())
    }

    async fn find_verification_token_by_hash(
        &self,
        token_hash: &str,
    ) -> IdentityResult<Option<EmailVerificationToken>> {
        let state = self.lock()?;
        Ok(state
            .token_hash_index
            .get(token_hash)
            .and_then(|id| state.tokens.get(id))
            .cloned())
    }

    async fn consume_verification_token(
        &self,
        token_id: Uuid,
        now: DateTime<Utc>,
    ) -> IdentityResult<()> {
        let mut state = self.lock()?;
        let token = state
            .tokens
            .get_mut(&token_id)
            .ok_or(IdentityError::InvalidVerificationToken)?;
        if token.consumed_at.is_some() {
            return Err(IdentityError::InvalidVerificationToken);
        }
        token.consumed_at = Some(now);
        Ok(())
    }

    async fn invalidate_outstanding_tokens(
        &self,
        user_id: Uuid,
        now: DateTime<Utc>,
    ) -> IdentityResult<()> {
        let mut state = self.lock()?;
        for token in state.tokens.values_mut() {
            if token.user_id == user_id && token.consumed_at.is_none() {
                token.consumed_at = Some(now);
            }
        }
        Ok(())
    }

    async fn mark_email_verified(
        &self,
        user_id: Uuid,
        verified_at: DateTime<Utc>,
    ) -> IdentityResult<UserAccount> {
        let mut state = self.lock()?;
        let account = state
            .users
            .get_mut(&user_id)
            .ok_or_else(|| IdentityError::Storage(format!("unknown user {user_id}")))?;
        account.email_verified_at = Some(verified_at);
        Ok(account.clone())
    }

    async fn append_audit_event(&self, event: AuditEvent) -> IdentityResult<()> {
        let mut state = self.lock()?;
        state.audit_log.push(event);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::identity::token::hash_token;

    fn token_for(user_id: Uuid, hash: &str, now: DateTime<Utc>) -> EmailVerificationToken {
        EmailVerificationToken {
            id: Uuid::new_v4(),
            user_id,
            token_hash: hash.to_string(),
            expires_at: now + chrono::Duration::hours(1),
            consumed_at: None,
            created_at: now,
        }
    }

    #[tokio::test]
    async fn create_user_rejects_duplicate_email() {
        let store = InMemoryIdentityStore::new();
        let now = Utc::now();
        store
            .create_user_with_credential("voter@example.com", "hash", now)
            .await
            .unwrap();
        let err = store
            .create_user_with_credential("voter@example.com", "hash2", now)
            .await
            .unwrap_err();
        assert_eq!(err, IdentityError::EmailAlreadyRegistered);
        assert_eq!(store.user_count(), 1);
    }

    #[tokio::test]
    async fn find_user_by_email_and_id() {
        let store = InMemoryIdentityStore::new();
        let account = store
            .create_user_with_credential("voter@example.com", "hash", Utc::now())
            .await
            .unwrap();
        assert_eq!(
            store.find_user_by_email("voter@example.com").await.unwrap().unwrap().id,
            account.id
        );
        assert_eq!(store.find_user_by_id(account.id).await.unwrap().unwrap().id, account.id);
        assert!(store.find_user_by_email("nobody@example.com").await.unwrap().is_none());
    }

    #[tokio::test]
    async fn token_is_single_use() {
        let store = InMemoryIdentityStore::new();
        let now = Utc::now();
        let account = store
            .create_user_with_credential("voter@example.com", "hash", now)
            .await
            .unwrap();
        let token = token_for(account.id, &hash_token("evt_x"), now);
        let token_id = token.id;
        store.insert_verification_token(token).await.unwrap();

        store.consume_verification_token(token_id, now).await.unwrap();
        let err = store.consume_verification_token(token_id, now).await.unwrap_err();
        assert_eq!(err, IdentityError::InvalidVerificationToken);
    }

    #[tokio::test]
    async fn invalidate_outstanding_tokens_consumes_them() {
        let store = InMemoryIdentityStore::new();
        let now = Utc::now();
        let account = store
            .create_user_with_credential("voter@example.com", "hash", now)
            .await
            .unwrap();
        store
            .insert_verification_token(token_for(account.id, &hash_token("evt_a"), now))
            .await
            .unwrap();
        store.invalidate_outstanding_tokens(account.id, now).await.unwrap();
        let tokens = store.verification_tokens();
        assert_eq!(tokens.len(), 1);
        assert!(tokens[0].is_consumed());
    }

    #[tokio::test]
    async fn mark_email_verified_sets_timestamp() {
        let store = InMemoryIdentityStore::new();
        let now = Utc::now();
        let account = store
            .create_user_with_credential("voter@example.com", "hash", now)
            .await
            .unwrap();
        let verified = store.mark_email_verified(account.id, now).await.unwrap();
        assert!(verified.is_email_verified());
        assert_eq!(verified.email_verified_at, Some(now));
    }

    #[tokio::test]
    async fn audit_events_are_appended() {
        let store = InMemoryIdentityStore::new();
        let id = Uuid::new_v4();
        store
            .append_audit_event(AuditEvent::for_user(id, "user.signup", serde_json::json!({})))
            .await
            .unwrap();
        assert_eq!(store.audit_events().len(), 1);
    }
}

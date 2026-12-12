//! Verification email message construction and delivery boundary.
//!
//! The service builds a [`VerificationEmail`] and hands it to an
//! [`EmailSender`]. Production wires an SMTP/SES sender; tests use
//! [`RecordingEmailSender`], which captures messages so assertions can inspect
//! the token that was "sent" without any network access.

use std::sync::{Arc, Mutex};

use async_trait::async_trait;

use crate::identity::error::{IdentityError, IdentityResult};

/// A rendered verification email.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerificationEmail {
    /// Recipient address (normalised).
    pub to: String,
    /// Subject line.
    pub subject: String,
    /// Plain-text body containing the verification link.
    pub body: String,
    /// The plaintext verification token embedded in the link.
    pub token: String,
    /// The full verification link the user clicks.
    pub verification_url: String,
}

/// Build the verification email for `email` and `token`.
///
/// `base_url` is the public application origin (e.g.
/// `https://app.votesocial.ca`); the link points at the frontend verification
/// route, which then calls `POST /auth/verify-email` with the token.
pub fn build_verification_email(
    email: &str,
    token: &str,
    base_url: &str,
) -> VerificationEmail {
    let base = base_url.trim_end_matches('/');
    let verification_url = format!("{base}/auth/verify-email?token={token}");
    let body = format!(
        "Welcome to Vote Social!\n\n\
         Confirm your email address to finish creating your account:\n\n\
         {verification_url}\n\n\
         This link expires in 24 hours and can only be used once.\n\
         If you did not create an account, you can ignore this email.\n"
    );
    VerificationEmail {
        to: email.to_string(),
        subject: "Verify your Vote Social email address".to_string(),
        body,
        token: token.to_string(),
        verification_url,
    }
}

/// Delivery boundary for verification emails.
#[async_trait]
pub trait EmailSender: Send + Sync {
    /// Deliver a verification email.
    async fn send_verification(&self, email: VerificationEmail) -> IdentityResult<()>;
}

/// An [`EmailSender`] that records every message in memory.
///
/// Used by tests and by the in-memory development wiring so the registration
/// flow is exercisable without an SMTP server.
#[derive(Debug, Clone, Default)]
pub struct RecordingEmailSender {
    sent: Arc<Mutex<Vec<VerificationEmail>>>,
}

impl RecordingEmailSender {
    /// Create an empty recorder.
    pub fn new() -> Self {
        Self::default()
    }

    /// Return a snapshot of every message sent so far.
    pub fn sent(&self) -> Vec<VerificationEmail> {
        self.sent.lock().expect("email recorder poisoned").clone()
    }

    /// Return the most recently sent message, if any.
    pub fn last(&self) -> Option<VerificationEmail> {
        self.sent.lock().expect("email recorder poisoned").last().cloned()
    }

    /// Number of messages sent so far.
    pub fn count(&self) -> usize {
        self.sent.lock().expect("email recorder poisoned").len()
    }
}

#[async_trait]
impl EmailSender for RecordingEmailSender {
    async fn send_verification(&self, email: VerificationEmail) -> IdentityResult<()> {
        self.sent
            .lock()
            .map_err(|_| IdentityError::Storage("email recorder poisoned".into()))?
            .push(email);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn email_contains_token_and_link() {
        let email = build_verification_email("voter@example.com", "evt_abc", "https://app.votesocial.ca/");
        assert_eq!(email.to, "voter@example.com");
        assert!(email.body.contains("evt_abc"));
        assert_eq!(
            email.verification_url,
            "https://app.votesocial.ca/auth/verify-email?token=evt_abc"
        );
        assert!(email.subject.contains("Verify"));
    }

    #[tokio::test]
    async fn recorder_captures_messages() {
        let sender = RecordingEmailSender::new();
        let email = build_verification_email("voter@example.com", "evt_abc", "https://app.votesocial.ca");
        sender.send_verification(email.clone()).await.unwrap();
        assert_eq!(sender.count(), 1);
        assert_eq!(sender.last().unwrap(), email);
    }
}

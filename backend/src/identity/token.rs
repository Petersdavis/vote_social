//! Opaque email verification token generation and hashing.
//!
//! Verification tokens are 256 bits of CSPRNG output, URL-safe base64 encoded
//! and prefixed with `evt_` (matching the `VerifyEmailRequest` example in
//! [`docs/API.md`](../../../docs/API.md) §1). Only the SHA-256 hash of the token
//! is persisted in `email_verification_token.token_hash` (migration `0002`), so
//! a database leak does not expose usable tokens.
//!
//! Tokens are single-use and expiring: the service marks a token consumed when
//! it is redeemed and rejects tokens past `expires_at`.

use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine as _;
use chrono::{DateTime, Duration, Utc};
use rand::RngCore;
use sha2::{Digest, Sha256};

/// Prefix applied to every plaintext verification token.
pub const TOKEN_PREFIX: &str = "evt_";

/// Number of random bytes in a token (256 bits).
pub const TOKEN_BYTES: usize = 32;

/// Default lifetime of a verification token.
pub const DEFAULT_TOKEN_TTL_HOURS: i64 = 24;

/// A freshly minted verification token.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IssuedToken {
    /// Plaintext token, sent to the user in the verification email.
    pub plaintext: String,
    /// SHA-256 hash of `plaintext`, persisted in the database.
    pub token_hash: String,
    /// When the token stops being valid.
    pub expires_at: DateTime<Utc>,
}

/// Generate a new random plaintext token (without hashing).
pub fn generate_token() -> String {
    let mut bytes = [0u8; TOKEN_BYTES];
    rand::thread_rng().fill_bytes(&mut bytes);
    format!("{TOKEN_PREFIX}{}", URL_SAFE_NO_PAD.encode(bytes))
}

/// Hash a plaintext token with SHA-256, returning lowercase hex.
pub fn hash_token(token: &str) -> String {
    let digest = Sha256::digest(token.as_bytes());
    let mut out = String::with_capacity(digest.len() * 2);
    for byte in digest {
        out.push_str(&format!("{byte:02x}"));
    }
    out
}

/// Mint a token that expires `ttl` after `now`.
pub fn issue_token(now: DateTime<Utc>, ttl: Duration) -> IssuedToken {
    let plaintext = generate_token();
    IssuedToken {
        token_hash: hash_token(&plaintext),
        plaintext,
        expires_at: now + ttl,
    }
}

/// Mint a token with the default lifetime.
pub fn issue_default_token(now: DateTime<Utc>) -> IssuedToken {
    issue_token(now, Duration::hours(DEFAULT_TOKEN_TTL_HOURS))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tokens_are_prefixed_and_unique() {
        let a = generate_token();
        let b = generate_token();
        assert!(a.starts_with(TOKEN_PREFIX));
        assert_ne!(a, b);
        // 32 bytes -> 43 base64 chars, plus the 4-char prefix.
        assert_eq!(a.len(), TOKEN_PREFIX.len() + 43);
    }

    #[test]
    fn hash_is_deterministic_and_not_the_token() {
        let token = generate_token();
        let hash = hash_token(&token);
        assert_eq!(hash, hash_token(&token));
        assert_ne!(hash, token);
        assert_eq!(hash.len(), 64);
        assert!(hash.chars().all(|c| c.is_ascii_hexdigit()));
    }

    #[test]
    fn issued_token_expires_after_ttl() {
        let now = Utc::now();
        let issued = issue_token(now, Duration::hours(2));
        assert_eq!(issued.expires_at, now + Duration::hours(2));
        assert_eq!(issued.token_hash, hash_token(&issued.plaintext));
    }

    #[test]
    fn default_token_uses_default_ttl() {
        let now = Utc::now();
        let issued = issue_default_token(now);
        assert_eq!(issued.expires_at, now + Duration::hours(DEFAULT_TOKEN_TTL_HOURS));
    }
}

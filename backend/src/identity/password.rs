//! Password hashing and verification.
//!
//! Passwords are hashed with **Argon2id** (the default algorithm of the
//! `argon2` crate) and stored as a PHC string in `user_credential.password_hash`
//! (migration `0002`). The plaintext password is never persisted or logged
//! (feature 1, bullet 1).
//!
//! Hashing is CPU-bound, so the async wrappers run it on the blocking thread
//! pool to avoid stalling the Tokio reactor.

use argon2::password_hash::{rand_core::OsRng, PasswordHash, PasswordHasher, PasswordVerifier, SaltString};
use argon2::Argon2;

use crate::identity::error::{IdentityError, IdentityResult};

/// Hash a plaintext password into a PHC string.
///
/// A fresh random salt is generated for every call, so hashing the same
/// password twice yields different hashes.
pub fn hash_password(password: &str) -> IdentityResult<String> {
    let salt = SaltString::generate(&mut OsRng);
    Argon2::default()
        .hash_password(password.as_bytes(), &salt)
        .map(|hash| hash.to_string())
        .map_err(|err| IdentityError::Storage(format!("password hashing failed: {err}")))
}

/// Verify a plaintext password against a stored PHC hash.
///
/// Returns `Ok(true)` on a match, `Ok(false)` on a mismatch, and an error only
/// when the stored hash is malformed.
pub fn verify_password(password: &str, stored_hash: &str) -> IdentityResult<bool> {
    let parsed = PasswordHash::new(stored_hash)
        .map_err(|err| IdentityError::Storage(format!("stored password hash is invalid: {err}")))?;
    Ok(Argon2::default()
        .verify_password(password.as_bytes(), &parsed)
        .is_ok())
}

/// Async wrapper around [`hash_password`] that runs on the blocking pool.
pub async fn hash_password_async(password: String) -> IdentityResult<String> {
    tokio::task::spawn_blocking(move || hash_password(&password))
        .await
        .map_err(|err| IdentityError::Storage(format!("password hashing task failed: {err}")))?
}

/// Async wrapper around [`verify_password`] that runs on the blocking pool.
pub async fn verify_password_async(password: String, stored_hash: String) -> IdentityResult<bool> {
    tokio::task::spawn_blocking(move || verify_password(&password, &stored_hash))
        .await
        .map_err(|err| IdentityError::Storage(format!("password verification task failed: {err}")))?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hash_is_not_plaintext_and_verifies() {
        let hash = hash_password("s3cret-min-12-chars").unwrap();
        assert_ne!(hash, "s3cret-min-12-chars");
        assert!(hash.starts_with("$argon2"));
        assert!(verify_password("s3cret-min-12-chars", &hash).unwrap());
    }

    #[test]
    fn wrong_password_does_not_verify() {
        let hash = hash_password("s3cret-min-12-chars").unwrap();
        assert!(!verify_password("wrong-password-123", &hash).unwrap());
    }

    #[test]
    fn hashes_are_salted() {
        let a = hash_password("s3cret-min-12-chars").unwrap();
        let b = hash_password("s3cret-min-12-chars").unwrap();
        assert_ne!(a, b);
    }

    #[test]
    fn malformed_hash_is_an_error() {
        assert!(verify_password("whatever", "not-a-phc-string").is_err());
    }

    #[tokio::test]
    async fn async_round_trip() {
        let hash = hash_password_async("s3cret-min-12-chars".to_string()).await.unwrap();
        assert!(verify_password_async("s3cret-min-12-chars".to_string(), hash)
            .await
            .unwrap());
    }
}

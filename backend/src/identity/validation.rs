//! Email and password validation rules.
//!
//! These rules are enforced at the API boundary before anything is persisted
//! (feature 22: "All request payloads are validated at the API boundary; only
//! validated data is persisted"). They are pure functions so they can be unit
//! tested without a database or an HTTP server.

use crate::identity::error::FieldIssue;

/// Minimum accepted password length, in characters.
///
/// The API examples in `docs/API.md` use 12-character passwords
/// (`"s3cret-min-12-chars"`), so 12 is the enforced floor.
pub const MIN_PASSWORD_LENGTH: usize = 12;

/// Maximum accepted password length, in characters.
///
/// Argon2 has no practical input limit, but bounding the length prevents
/// trivially expensive hashing of megabyte-sized inputs.
pub const MAX_PASSWORD_LENGTH: usize = 1024;

/// Maximum accepted email length, in characters (RFC 5321 practical limit).
pub const MAX_EMAIL_LENGTH: usize = 254;

/// Normalise an email address for storage and lookup.
///
/// Trims surrounding whitespace and lower-cases the whole address, matching the
/// `user_email_lowercase` CHECK constraint in migration `0002`.
pub fn normalize_email(email: &str) -> String {
    email.trim().to_lowercase()
}

/// Validate a raw email address, returning the normalised form on success.
///
/// The check is intentionally conservative rather than RFC-complete: it
/// requires exactly one `@`, a non-empty local part, a dotted domain with
/// non-empty labels, no whitespace, and a bounded length.
pub fn validate_email(email: &str) -> Result<String, FieldIssue> {
    let normalized = normalize_email(email);

    if normalized.is_empty() {
        return Err(FieldIssue::new("email", "required"));
    }
    if normalized.len() > MAX_EMAIL_LENGTH {
        return Err(FieldIssue::new("email", "too_long"));
    }
    if normalized.chars().any(char::is_whitespace) {
        return Err(FieldIssue::new("email", "invalid_format"));
    }

    let mut parts = normalized.split('@');
    let local = parts.next().unwrap_or_default();
    let domain = parts.next().unwrap_or_default();
    if parts.next().is_some() || local.is_empty() || domain.is_empty() {
        return Err(FieldIssue::new("email", "invalid_format"));
    }
    if !domain.contains('.') || domain.starts_with('.') || domain.ends_with('.') {
        return Err(FieldIssue::new("email", "invalid_format"));
    }
    if domain.split('.').any(str::is_empty) {
        return Err(FieldIssue::new("email", "invalid_format"));
    }

    Ok(normalized)
}

/// Validate a plaintext password.
///
/// Rejects passwords shorter than [`MIN_PASSWORD_LENGTH`] or longer than
/// [`MAX_PASSWORD_LENGTH`], and passwords that are entirely whitespace.
pub fn validate_password(password: &str) -> Result<(), FieldIssue> {
    if password.is_empty() {
        return Err(FieldIssue::new("password", "required"));
    }
    if password.trim().is_empty() {
        return Err(FieldIssue::new("password", "invalid_format"));
    }
    let length = password.chars().count();
    if length < MIN_PASSWORD_LENGTH {
        return Err(FieldIssue::new("password", "too_short"));
    }
    if length > MAX_PASSWORD_LENGTH {
        return Err(FieldIssue::new("password", "too_long"));
    }
    Ok(())
}

/// Validate a registration request, returning the normalised email.
///
/// Collects *all* field issues so the client can fix them in one round trip.
pub fn validate_registration(email: &str, password: &str) -> Result<String, Vec<FieldIssue>> {
    let mut issues = Vec::new();
    let normalized = match validate_email(email) {
        Ok(value) => Some(value),
        Err(issue) => {
            issues.push(issue);
            None
        }
    };
    if let Err(issue) = validate_password(password) {
        issues.push(issue);
    }

    match (normalized, issues.is_empty()) {
        (Some(email), true) => Ok(email),
        _ => Err(issues),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_trims_and_lowercases() {
        assert_eq!(normalize_email("  Voter@Example.COM "), "voter@example.com");
    }

    #[test]
    fn valid_email_is_normalised() {
        assert_eq!(validate_email("Voter@Example.com").unwrap(), "voter@example.com");
    }

    #[test]
    fn empty_email_is_required() {
        let issue = validate_email("   ").unwrap_err();
        assert_eq!(issue.field, "email");
        assert_eq!(issue.issue, "required");
    }

    #[test]
    fn email_without_at_is_invalid() {
        assert_eq!(validate_email("voter.example.com").unwrap_err().issue, "invalid_format");
    }

    #[test]
    fn email_with_multiple_at_is_invalid() {
        assert_eq!(validate_email("a@b@c.com").unwrap_err().issue, "invalid_format");
    }

    #[test]
    fn email_without_dotted_domain_is_invalid() {
        assert_eq!(validate_email("voter@localhost").unwrap_err().issue, "invalid_format");
    }

    #[test]
    fn email_with_empty_domain_label_is_invalid() {
        assert_eq!(validate_email("voter@example..com").unwrap_err().issue, "invalid_format");
    }

    #[test]
    fn email_with_whitespace_is_invalid() {
        assert_eq!(validate_email("vo ter@example.com").unwrap_err().issue, "invalid_format");
    }

    #[test]
    fn email_too_long_is_rejected() {
        let long = format!("{}@example.com", "a".repeat(MAX_EMAIL_LENGTH));
        assert_eq!(validate_email(&long).unwrap_err().issue, "too_long");
    }

    #[test]
    fn short_password_is_rejected() {
        assert_eq!(validate_password("short").unwrap_err().issue, "too_short");
    }

    #[test]
    fn empty_password_is_required() {
        assert_eq!(validate_password("").unwrap_err().issue, "required");
    }

    #[test]
    fn whitespace_password_is_invalid() {
        assert_eq!(validate_password("            ").unwrap_err().issue, "invalid_format");
    }

    #[test]
    fn twelve_char_password_is_accepted() {
        assert!(validate_password("s3cret-min-12-chars").is_ok());
    }

    #[test]
    fn registration_collects_all_issues() {
        let issues = validate_registration("bad", "short").unwrap_err();
        assert_eq!(issues.len(), 2);
        assert_eq!(issues[0].field, "email");
        assert_eq!(issues[1].field, "password");
    }

    #[test]
    fn registration_returns_normalised_email() {
        let email = validate_registration("Voter@Example.com", "s3cret-min-12-chars").unwrap();
        assert_eq!(email, "voter@example.com");
    }
}

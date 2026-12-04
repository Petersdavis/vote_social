//! Runtime configuration, sourced from environment variables.
//!
//! The backend targets a single unified PostgreSQL database (see
//! `FEATURES.md`, "Pinned decision — single unified schema"), so there is
//! exactly one database URL to configure.

use std::env;

/// Default bind address for the HTTP server.
pub const DEFAULT_BIND_ADDR: &str = "0.0.0.0:8080";

/// Application configuration.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Config {
    /// Address the Axum server binds to, e.g. `0.0.0.0:8080`.
    pub bind_addr: String,
    /// Connection string for the unified PostgreSQL database.
    pub database_url: String,
}

impl Config {
    /// Build a configuration from the current process environment.
    ///
    /// Reads `BIND_ADDR` (optional) and `DATABASE_URL` (required).
    pub fn from_env() -> anyhow::Result<Self> {
        let bind_addr = env::var("BIND_ADDR").unwrap_or_else(|_| DEFAULT_BIND_ADDR.to_string());
        let database_url = env::var("DATABASE_URL")
            .map_err(|_| anyhow::anyhow!("DATABASE_URL must be set"))?;
        Self::new(bind_addr, database_url)
    }

    /// Build a configuration from explicit values, validating them.
    pub fn new(bind_addr: impl Into<String>, database_url: impl Into<String>) -> anyhow::Result<Self> {
        let bind_addr = bind_addr.into();
        let database_url = database_url.into();

        if bind_addr.trim().is_empty() {
            anyhow::bail!("bind address must not be empty");
        }
        if database_url.trim().is_empty() {
            anyhow::bail!("database url must not be empty");
        }

        Ok(Self {
            bind_addr,
            database_url,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn new_accepts_valid_values() {
        let cfg = Config::new("127.0.0.1:9000", "postgres://u:p@localhost/db").unwrap();
        assert_eq!(cfg.bind_addr, "127.0.0.1:9000");
        assert_eq!(cfg.database_url, "postgres://u:p@localhost/db");
    }

    #[test]
    fn new_rejects_empty_bind_addr() {
        assert!(Config::new("  ", "postgres://u:p@localhost/db").is_err());
    }

    #[test]
    fn new_rejects_empty_database_url() {
        assert!(Config::new("0.0.0.0:8080", "").is_err());
    }
}

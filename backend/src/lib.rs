//! Vote Social backend library.
//!
//! This crate is the application backend described in `Readme.md`:
//! an Axum HTTP API backed by a single unified PostgreSQL schema (with the
//! `pgvector` extension) and Apalis background jobs.
//!
//! The modules below are intentionally thin at this stage — the goal of the
//! current task is to provide a working Rust development container, so the
//! crate only needs to compile, expose a health endpoint, and give the
//! container something real to build and test.
//!
//! The [`identity`] module implements the first slice of feature section 1
//! (registration + email verification) from `FEATURES.md` / `docs/API.md`.

pub mod config;
pub mod identity;
pub mod routes;

pub use config::Config;
pub use identity::{IdentityService, IdentityState, InMemoryIdentityStore};
pub use routes::router;

/// Crate version, surfaced by the health endpoint.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

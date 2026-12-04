-- 0001_extensions_and_enums.sql
-- ============================================================================
-- Vote Social — unified PostgreSQL schema: extensions and shared enum types.
--
-- PINNED DECISION: Vote Social uses a SINGLE UNIFIED PostgreSQL schema. All
-- relational data AND all vector embeddings live in this one database, in the
-- `public` schema, under one migration lineage. There is no second database
-- and no separate vector store. The `vector` extension (pgvector) is enabled
-- here, in the same database, so the `embedding` table (migration 0016) can
-- store vectors alongside the relational rows they describe.
--
-- Every enum below is shared by more than one table, so it is declared once
-- here and referenced by name from the later migrations. Enums that are only
-- used by a single table are declared inline in that table's migration.
-- ============================================================================

-- pgvector: required for the `embedding` table. `IF NOT EXISTS` keeps the
-- migration idempotent on databases where the extension is pre-installed.
CREATE EXTENSION IF NOT EXISTS vector;

-- gen_random_uuid() lives in pgcrypto on older servers; on PostgreSQL 13+ it
-- is built in, but enabling pgcrypto is harmless and keeps us portable.
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------------
-- Governance tiers (Canadian civic geography)
-- ---------------------------------------------------------------------------
-- Used by `boundary`, `election_race`, `policy`, and `user_boundary`. The
-- ordering matters: it is the coarse-to-fine civic hierarchy.
CREATE TYPE governance_tier AS ENUM (
    'regional',
    'councilor',
    'mayoral',
    'provincial',
    'federal'
);

-- ---------------------------------------------------------------------------
-- Role flags declared on a user profile
-- ---------------------------------------------------------------------------
CREATE TYPE user_role_flag AS ENUM (
    'candidate',
    'org_representative',
    'journalist'
);

-- ---------------------------------------------------------------------------
-- Verification state (account-level and per-check)
-- ---------------------------------------------------------------------------
CREATE TYPE verification_state AS ENUM (
    'unverified',
    'pending',
    'verified',
    'failed',
    'expired'
);

-- ---------------------------------------------------------------------------
-- Generic moderation / review decision
-- ---------------------------------------------------------------------------
CREATE TYPE review_decision AS ENUM (
    'pending',
    'approved',
    'rejected'
);

-- ---------------------------------------------------------------------------
-- Visibility of user-authored content
-- ---------------------------------------------------------------------------
CREATE TYPE visibility AS ENUM (
    'public',
    'private'
);

-- ---------------------------------------------------------------------------
-- Polymorphic "owning entity" discriminator
-- ---------------------------------------------------------------------------
-- Several tables (file, post, issue, policy, subscription, embedding, ...) can
-- be attached to a user, a candidate profile, or a voting organization. This
-- enum names the three possible owners so those tables can carry a single
-- (entity_type, entity_id) pair instead of three nullable FK columns.
CREATE TYPE entity_type AS ENUM (
    'user',
    'candidate_profile',
    'voting_organization'
);

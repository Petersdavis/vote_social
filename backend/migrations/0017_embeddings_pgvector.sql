-- 0017_embeddings_pgvector.sql
-- ============================================================================
-- Feature section 19 — Semantic Search & Embeddings (pgvector).
--
-- PINNED DECISION: embeddings live in the SAME unified PostgreSQL schema as
-- the relational data. The `vector` extension is enabled in migration 0001;
-- this table stores one embedding row per (source_type, source_id, model).
-- There is no separate vector store.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- embedding — vector embedding for a piece of civic content.
-- ---------------------------------------------------------------------------
CREATE TABLE embedding (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- Source discriminator: issue | policy | post | candidate_profile |
    -- voting_organization (feature 19, bullet 1).
    source_type     TEXT NOT NULL,
    source_id       UUID NOT NULL,
    -- Reproducibility metadata (feature 19, bullet 3).
    model_name      TEXT NOT NULL,
    dimensions      INTEGER NOT NULL,
    -- Source revision the vector was computed from; bumped when the source
    -- text changes so stale vectors are identifiable (feature 19, bullet 4).
    source_revision INTEGER NOT NULL DEFAULT 1,
    -- The vector itself. Dimension is fixed at 1536 (text-embedding-3-small);
    -- a different model would use a different table/column or a re-embed.
    embedding       vector(1536) NOT NULL,
    -- Boundary scope so semantic search can be filtered (feature 19, bullet 2).
    boundary_url    TEXT REFERENCES boundary(url) ON DELETE SET NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT embedding_source_type CHECK (
        source_type IN ('issue', 'policy', 'post', 'candidate_profile', 'voting_organization')
    ),
    CONSTRAINT embedding_dimensions_positive CHECK (dimensions > 0),
    -- One current embedding per (source, model).
    CONSTRAINT embedding_source_model_unique UNIQUE (source_type, source_id, model_name)
);

CREATE INDEX embedding_source_idx ON embedding (source_type, source_id);
CREATE INDEX embedding_boundary_idx ON embedding (boundary_url);

-- Approximate nearest-neighbour index over cosine distance. HNSW is used
-- because it gives good recall without a training pass and supports inserts
-- (content is re-embedded continuously).
CREATE INDEX embedding_vector_hnsw_idx ON embedding
    USING hnsw (embedding vector_cosine_ops);

-- ---------------------------------------------------------------------------
-- embedding_job_progress — resumable backfill progress (feature 19, bullet 5).
-- ---------------------------------------------------------------------------
CREATE TABLE embedding_job_progress (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_type     TEXT NOT NULL,
    model_name      TEXT NOT NULL,
    -- Cursor into the source table so a partial run can resume.
    last_source_id  UUID,
    processed_count INTEGER NOT NULL DEFAULT 0,
    state           TEXT NOT NULL DEFAULT 'pending', -- pending | running | completed | failed
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT embedding_job_progress_state CHECK (
        state IN ('pending', 'running', 'completed', 'failed')
    ),
    CONSTRAINT embedding_job_progress_unique UNIQUE (source_type, model_name)
);

-- 0020_pgvector_search.sql
-- ============================================================================
-- Feature section 19 — Semantic Search & Embeddings (pgvector): search layer.
--
-- PINNED DECISION: this migration stays inside the SINGLE UNIFIED PostgreSQL
-- schema. It adds no new database and no separate vector store; it only
-- extends the `embedding` table (migration 0017) and adds SQL functions that
-- run nearest-neighbour queries against the pgvector column in the same
-- database, so boundary scoping is a plain JOIN against `boundary`.
--
-- What this migration adds:
--   1. `embedding.content_hash` — a cheap fingerprint of the source text so
--      the re-embed job can detect changed content without diffing full text
--      (feature 19, bullet 4: stale vectors must be identifiable).
--   2. An explicitly-tuned HNSW index (m / ef_construction) replacing the
--      default-parameter index from 0017, so recall/latency are documented
--      and reproducible.
--   3. `semantic_search(...)` — cosine-distance nearest-neighbour search with
--      source-type filtering and boundary scoping (feature 19, bullet 2).
--   4. `related_content(...)` — "find related issues/policies by meaning"
--      using a source row's own stored embedding (feature 19, bullet 3).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. content_hash — cheap source-change detection.
-- ---------------------------------------------------------------------------
ALTER TABLE embedding
    ADD COLUMN content_hash TEXT;

COMMENT ON COLUMN embedding.content_hash IS
    'Fingerprint (e.g. sha256 hex) of the source text the vector was computed from; compared by the re-embed job to detect stale vectors.';

-- ---------------------------------------------------------------------------
-- 2. Explicitly-tuned HNSW index.
-- ---------------------------------------------------------------------------
-- Drop the default-parameter index created in 0017 and recreate it with
-- documented parameters. `m` bounds the number of connections per node and
-- `ef_construction` trades build time for recall. These values are a sane
-- starting point for a civic-content corpus of this size.
DROP INDEX IF EXISTS embedding_vector_hnsw_idx;

CREATE INDEX embedding_vector_hnsw_idx ON embedding
    USING hnsw (embedding vector_cosine_ops)
    WITH (m = 16, ef_construction = 64);

-- ---------------------------------------------------------------------------
-- 3. semantic_search — nearest-neighbour search with boundary scoping.
-- ---------------------------------------------------------------------------
-- Returns the closest embeddings to `query_embedding`, optionally restricted
-- to a set of source types and to a boundary (or its descendants are NOT
-- implied — callers pass the exact boundary_url they want to scope to).
-- `distance` is cosine distance in [0, 2]; lower is closer.
CREATE OR REPLACE FUNCTION semantic_search(
    query_embedding vector(1536),
    source_types    TEXT[] DEFAULT NULL,
    scope_boundary  TEXT   DEFAULT NULL,
    match_limit     INTEGER DEFAULT 10
)
RETURNS TABLE (
    source_type TEXT,
    source_id   UUID,
    model_name  TEXT,
    distance    DOUBLE PRECISION
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        e.source_type,
        e.source_id,
        e.model_name,
        (e.embedding <=> query_embedding)::DOUBLE PRECISION AS distance
    FROM embedding e
    WHERE (source_types IS NULL OR e.source_type = ANY (source_types))
      AND (scope_boundary IS NULL OR e.boundary_url = scope_boundary)
    ORDER BY e.embedding <=> query_embedding
    LIMIT GREATEST(match_limit, 0);
$$;

COMMENT ON FUNCTION semantic_search(vector, TEXT[], TEXT, INTEGER) IS
    'Cosine-distance nearest-neighbour search over the unified embedding table, with optional source-type and boundary scoping (feature 19).';

-- ---------------------------------------------------------------------------
-- 4. related_content — "find related content by meaning".
-- ---------------------------------------------------------------------------
-- Given a source row, reuse its stored embedding to find the nearest OTHER
-- embeddings, excluding the source itself. This backs GET /search/related.
CREATE OR REPLACE FUNCTION related_content(
    p_source_type TEXT,
    p_source_id   UUID,
    match_limit   INTEGER DEFAULT 10
)
RETURNS TABLE (
    source_type TEXT,
    source_id   UUID,
    model_name  TEXT,
    distance    DOUBLE PRECISION
)
LANGUAGE sql
STABLE
AS $$
    WITH anchor AS (
        SELECT embedding
        FROM embedding
        WHERE source_type = p_source_type
          AND source_id = p_source_id
        ORDER BY source_revision DESC
        LIMIT 1
    )
    SELECT
        e.source_type,
        e.source_id,
        e.model_name,
        (e.embedding <=> a.embedding)::DOUBLE PRECISION AS distance
    FROM embedding e
    CROSS JOIN anchor a
    WHERE NOT (e.source_type = p_source_type AND e.source_id = p_source_id)
    ORDER BY e.embedding <=> a.embedding
    LIMIT GREATEST(match_limit, 0);
$$;

COMMENT ON FUNCTION related_content(TEXT, UUID, INTEGER) IS
    'Finds content semantically related to a given source row by reusing its stored embedding (feature 19, GET /search/related).';

-- 0016_files_and_media.sql
-- ============================================================================
-- Feature section 17 — Files & Media.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- file — an uploaded file record (feature 17).
-- ---------------------------------------------------------------------------
CREATE TABLE file (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- Uploader (directly or as an admin of the owning entity).
    uploaded_by_user_id UUID NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
    -- Owning entity (feature 17, bullet 7). Nullable for a user's own avatar.
    owner_entity_type   entity_type,
    owner_entity_id     UUID,
    -- File classification (feature 17, bullet 1).
    file_type           TEXT NOT NULL,      -- avatar | bio_cv | platform_doc | media_clip | disclosure
    title               TEXT,
    mime_type           TEXT NOT NULL,
    url                 TEXT NOT NULL,
    size_bytes          BIGINT,
    -- Validation outcome (feature 17, bullet 4).
    validation_state    TEXT NOT NULL DEFAULT 'pending', -- pending | valid | rejected
    -- Soft-delete so the URL stops resolving (feature 17, bullet 3).
    deleted_at          TIMESTAMPTZ,
    uploaded_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT file_owner_entity_pair CHECK (
        (owner_entity_type IS NULL AND owner_entity_id IS NULL)
        OR (owner_entity_type IS NOT NULL AND owner_entity_id IS NOT NULL)
    ),
    CONSTRAINT file_size_non_negative CHECK (size_bytes IS NULL OR size_bytes >= 0),
    CONSTRAINT file_validation_state CHECK (validation_state IN ('pending', 'valid', 'rejected'))
);

CREATE INDEX file_uploader_idx ON file (uploaded_by_user_id);
CREATE INDEX file_owner_idx ON file (owner_entity_type, owner_entity_id);
CREATE INDEX file_type_idx ON file (file_type);

-- 0019_cross_references_and_triggers.sql
-- ============================================================================
-- Cross-table references that could not be declared inline (because the
-- referenced table is created later in the lineage) plus the shared
-- `updated_at` maintenance trigger.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Deferred foreign keys
-- ---------------------------------------------------------------------------

-- election_result.candidate_profile_id -> candidate_profile (0007).
ALTER TABLE election_result
    ADD CONSTRAINT election_result_candidate_fk
    FOREIGN KEY (candidate_profile_id)
    REFERENCES candidate_profile(id) ON DELETE SET NULL;

-- ---------------------------------------------------------------------------
-- updated_at maintenance
-- ---------------------------------------------------------------------------
-- A single trigger function bumps `updated_at` on every UPDATE for the tables
-- that carry the column, so the API layer never has to remember to set it.
CREATE OR REPLACE FUNCTION set_updated_at() RETURNS trigger AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$
DECLARE
    t TEXT;
    tables TEXT[] := ARRAY[
        'user', 'user_profile', 'verification', 'domain_verification',
        'boundary', 'postal_zone', 'polling_subdivision', 'polling_station',
        'election_cycle', 'election_race', 'civic_event',
        'candidate_profile', 'candidate_survey_answer', 'voting_organization',
        'voter_guide', 'issue', 'issue_vote', 'policy', 'policy_stance',
        'post', 'post_vote', 'voter_pledge', 'org_pledge',
        'lawn_sign_request', 'volunteer_shift', 'testimonial',
        'notification_settings', 'badge_definition', 'embedding',
        'embedding_job_progress', 'admin_ownership_rule'
    ];
BEGIN
    FOREACH t IN ARRAY tables LOOP
        EXECUTE format(
            'CREATE TRIGGER %I_set_updated_at
             BEFORE UPDATE ON %I
             FOR EACH ROW EXECUTE FUNCTION set_updated_at()',
            t, t
        );
    END LOOP;
END;
$$;

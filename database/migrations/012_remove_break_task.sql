BEGIN;

-- Preserve any historical task links written by older clients outside the
-- public domain model before removing the obsolete column.
CREATE SCHEMA IF NOT EXISTS app_internal;
CREATE TABLE IF NOT EXISTS app_internal.break_task_links_archive (
    break_id BIGINT PRIMARY KEY,
    user_id BIGINT NOT NULL,
    task_id BIGINT NOT NULL,
    archived_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO app_internal.break_task_links_archive (break_id, user_id, task_id)
SELECT id, user_id, task_id FROM breaks WHERE task_id IS NOT NULL
ON CONFLICT (break_id) DO NOTHING;

-- Preserve the session API shape while removing the view's dependency on
-- breaks.task_id before dropping the column.
CREATE OR REPLACE VIEW session_records AS
SELECT work.id, work.user_id, work.task_id, work.session_type,
       work.planned_duration_seconds, work.elapsed_seconds, work.status,
       ARRAY[]::TEXT[] AS break_activities, NULL::SMALLINT AS readiness_score,
       work.started_at, work.state_changed_at, work.ended_at
FROM pomodoro_sessions AS work
UNION ALL
SELECT break.id, break.user_id, NULL::BIGINT AS task_id,
       break.break_type AS session_type,
       break.planned_duration_seconds, break.elapsed_seconds, break.status,
       ARRAY(
           SELECT activity.activity_code FROM break_activities AS activity
           WHERE activity.break_id = break.id ORDER BY activity.selection_order
       ) AS break_activities,
       break.readiness_score, break.started_at, break.state_changed_at, break.ended_at
FROM breaks AS break;

ALTER TABLE breaks DROP COLUMN task_id;

COMMIT;

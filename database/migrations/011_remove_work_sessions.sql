BEGIN;

-- Keep legacy writes from racing with the cutover check and deletion.
LOCK TABLE pomodoro_sessions, breaks IN ACCESS EXCLUSIVE MODE;
DO $$
BEGIN
    IF to_regclass('public.work_sessions') IS NOT NULL THEN
        EXECUTE 'LOCK TABLE work_sessions IN ACCESS EXCLUSIVE MODE';
    END IF;
END $$;

-- Every work session and break must already be represented by the two
-- domain tables before the redundant work copy is removed.
DO $$
BEGIN
    IF to_regclass('public.work_sessions') IS NOT NULL AND (
    EXISTS (
        SELECT id, user_id, task_id, session_type, planned_duration_seconds,
               elapsed_seconds, status, break_activities, readiness_score,
               started_at, state_changed_at, ended_at
        FROM pomodoro_sessions
        EXCEPT
        SELECT id, user_id, task_id, session_type, planned_duration_seconds,
               elapsed_seconds, status, break_activities, readiness_score,
               started_at, state_changed_at, ended_at
        FROM session_records
    ) OR EXISTS (
        SELECT id, user_id, task_id, session_type, planned_duration_seconds,
               elapsed_seconds, status, break_activities, readiness_score,
               started_at, state_changed_at, ended_at
        FROM session_records
        EXCEPT
        SELECT id, user_id, task_id, session_type, planned_duration_seconds,
               elapsed_seconds, status, break_activities, readiness_score,
               started_at, state_changed_at, ended_at
        FROM pomodoro_sessions
    )) THEN
        RAISE EXCEPTION 'session cutover aborted: source and domain tables differ';
    END IF;
END $$;

-- Stop mirroring before removing break rows from the legacy table.
DROP TRIGGER IF EXISTS sync_session_domain_tables_trigger ON pomodoro_sessions;
DROP TRIGGER IF EXISTS zz_refresh_session_achievements_trigger ON pomodoro_sessions;
DELETE FROM pomodoro_sessions WHERE session_type <> 'work';
ALTER TABLE pomodoro_sessions DROP COLUMN IF EXISTS break_activities;
ALTER TABLE pomodoro_sessions DROP COLUMN IF EXISTS readiness_score;

-- The one existing sequence supplies globally unique IDs for both tables.
SELECT setval(
    'pomodoro_sessions_id_seq',
    GREATEST(
        COALESCE((SELECT MAX(id) FROM pomodoro_sessions), 0),
        COALESCE((SELECT MAX(id) FROM breaks), 0),
        (SELECT last_value FROM pomodoro_sessions_id_seq)
    ) + 1,
    FALSE
);
ALTER TABLE breaks ALTER COLUMN id SET DEFAULT nextval('pomodoro_sessions_id_seq');
ALTER TABLE breaks ALTER COLUMN status SET DEFAULT 'running';
ALTER TABLE breaks ALTER COLUMN started_at SET DEFAULT NOW();
ALTER TABLE breaks ALTER COLUMN state_changed_at SET DEFAULT NOW();

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'pomodoro_sessions_work_only_check'
    ) THEN
        ALTER TABLE pomodoro_sessions ADD CONSTRAINT pomodoro_sessions_work_only_check
            CHECK (session_type = 'work');
    END IF;
END $$;
CREATE UNIQUE INDEX IF NOT EXISTS breaks_one_active_per_user_idx
    ON breaks(user_id) WHERE status IN ('running', 'paused');

-- A partial unique index on each table alone does not prevent one work timer
-- and one break from being active together.
CREATE OR REPLACE FUNCTION reject_parallel_active_sessions()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status IN ('running', 'paused') THEN
        PERFORM pg_advisory_xact_lock(NEW.user_id);
        IF EXISTS (
            SELECT 1 FROM pomodoro_sessions
            WHERE user_id = NEW.user_id AND status IN ('running', 'paused')
              AND id <> NEW.id
        ) OR EXISTS (
            SELECT 1 FROM breaks
            WHERE user_id = NEW.user_id AND status IN ('running', 'paused')
              AND id <> NEW.id
        ) THEN
            RAISE EXCEPTION USING
                ERRCODE = '23505',
                CONSTRAINT = 'one_active_session_per_user',
                MESSAGE = 'active timer already exists';
        END IF;
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS pomodoro_sessions_one_active_trigger ON pomodoro_sessions;
CREATE TRIGGER pomodoro_sessions_one_active_trigger
BEFORE INSERT OR UPDATE OF status, user_id ON pomodoro_sessions
FOR EACH ROW EXECUTE FUNCTION reject_parallel_active_sessions();
DROP TRIGGER IF EXISTS breaks_one_active_trigger ON breaks;
CREATE TRIGGER breaks_one_active_trigger
BEFORE INSERT OR UPDATE OF status, user_id ON breaks
FOR EACH ROW EXECUTE FUNCTION reject_parallel_active_sessions();

-- Preserve the existing read shape for history, statistics, and the API.
CREATE OR REPLACE VIEW session_records AS
SELECT work.id, work.user_id, work.task_id, work.session_type,
       work.planned_duration_seconds, work.elapsed_seconds, work.status,
       ARRAY[]::TEXT[] AS break_activities, NULL::SMALLINT AS readiness_score,
       work.started_at, work.state_changed_at, work.ended_at
FROM pomodoro_sessions AS work
UNION ALL
SELECT break.id, break.user_id, break.task_id, break.break_type AS session_type,
       break.planned_duration_seconds, break.elapsed_seconds, break.status,
       ARRAY(
           SELECT activity.activity_code FROM break_activities AS activity
           WHERE activity.break_id = break.id ORDER BY activity.selection_order
       ) AS break_activities,
       break.readiness_score, break.started_at, break.state_changed_at, break.ended_at
FROM breaks AS break;

CREATE OR REPLACE FUNCTION refresh_user_achievements(target_user_id BIGINT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = target_user_id) THEN
        RETURN;
    END IF;

    INSERT INTO user_achievements (user_id, achievement_id)
    WITH work_totals AS (
        SELECT COUNT(*) FILTER (
                   WHERE elapsed_seconds >= planned_duration_seconds
               ) AS completed_pomodoros,
               COALESCE(SUM(elapsed_seconds), 0) AS focus_seconds
        FROM pomodoro_sessions
        WHERE user_id = target_user_id AND session_type = 'work' AND status = 'completed'
    ), task_totals AS (
        SELECT COUNT(*) AS completed_tasks FROM tasks
        WHERE user_id = target_user_id AND status = 'completed'
    ), activity_dates AS (
        SELECT DISTINCT (started_at AT TIME ZONE 'Europe/Moscow')::DATE AS activity_date
        FROM pomodoro_sessions
        WHERE user_id = target_user_id AND session_type = 'work' AND status = 'completed'
          AND elapsed_seconds >= planned_duration_seconds
    ), activity_groups AS (
        SELECT activity_date,
               activity_date - ROW_NUMBER() OVER (ORDER BY activity_date)::INTEGER AS streak_group
        FROM activity_dates
    ), streak_lengths AS (
        SELECT COUNT(*) AS streak_days FROM activity_groups GROUP BY streak_group
    ), metrics AS (
        SELECT work_totals.completed_pomodoros,
               work_totals.focus_seconds,
               task_totals.completed_tasks,
               COALESCE((SELECT MAX(streak_days) FROM streak_lengths), 0) AS longest_streak
        FROM work_totals CROSS JOIN task_totals
    )
    SELECT target_user_id, achievement.id
    FROM achievements AS achievement CROSS JOIN metrics
    WHERE CASE achievement.metric_code
        WHEN 'completed_pomodoros' THEN metrics.completed_pomodoros
        WHEN 'focus_seconds' THEN metrics.focus_seconds
        WHEN 'completed_tasks' THEN metrics.completed_tasks
        WHEN 'longest_streak' THEN metrics.longest_streak
    END >= achievement.target_value
    ON CONFLICT DO NOTHING;
END $$;


CREATE TRIGGER zz_refresh_session_achievements_trigger
AFTER INSERT OR UPDATE OR DELETE ON pomodoro_sessions
FOR EACH ROW EXECUTE FUNCTION refresh_changed_user_achievements();

DROP FUNCTION IF EXISTS sync_session_domain_tables();
DROP TABLE IF EXISTS work_sessions;

COMMIT;

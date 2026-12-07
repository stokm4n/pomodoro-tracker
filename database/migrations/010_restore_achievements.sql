BEGIN;

-- Restore the achievement catalog and unlock records removed by 009.
-- An already applied migration cannot be edited safely on a live database.
CREATE TABLE IF NOT EXISTS achievements (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    icon TEXT NOT NULL,
    metric_code TEXT NOT NULL CHECK (metric_code IN (
        'completed_pomodoros', 'focus_seconds', 'completed_tasks', 'longest_streak'
    )),
    target_value BIGINT NOT NULL CHECK (target_value > 0)
);

CREATE TABLE IF NOT EXISTS user_achievements (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    achievement_id TEXT NOT NULL REFERENCES achievements(id),
    unlocked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, achievement_id)
);


INSERT INTO achievements (id, title, description, icon, metric_code, target_value) VALUES
    ('first-pomodoro', 'Первый шаг', 'Завершить первую фокус-сессию.', '🍅', 'completed_pomodoros', 1),
    ('ten-pomodoros', 'Набираем темп', 'Завершить 10 фокус-сессий.', '⚡', 'completed_pomodoros', 10),
    ('fifty-pomodoros', 'Полсотни', 'Завершить 50 фокус-сессий.', '🏅', 'completed_pomodoros', 50),
    ('hundred-pomodoros', 'Мастер фокуса', 'Завершить 100 фокус-сессий.', '🏆', 'completed_pomodoros', 100),
    ('five-hours', 'Пять часов концентрации', 'Накопить пять часов чистого фокуса.', '⏳', 'focus_seconds', 18000),
    ('ten-tasks', 'Задача за задачей', 'Полностью выполнить 10 задач.', '✓', 'completed_tasks', 10),
    ('three-day-streak', 'Три дня в ритме', 'Работать по Pomodoro три дня подряд.', '🔥', 'longest_streak', 3),
    ('seven-day-streak', 'Неделя дисциплины', 'Поддерживать серию семь дней подряд.', '🌟', 'longest_streak', 7)
ON CONFLICT (id) DO NOTHING;


-- Achievement rows record the first time a condition was observed. Existing
-- accounts are backfilled below; their original unlock timestamps are unknown.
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
        FROM work_sessions
        WHERE user_id = target_user_id AND status = 'completed'
    ), task_totals AS (
        SELECT COUNT(*) AS completed_tasks FROM tasks
        WHERE user_id = target_user_id AND status = 'completed'
    ), activity_dates AS (
        SELECT DISTINCT (started_at AT TIME ZONE 'Europe/Moscow')::DATE AS activity_date
        FROM work_sessions
        WHERE user_id = target_user_id AND status = 'completed'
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

CREATE OR REPLACE FUNCTION refresh_changed_user_achievements() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM refresh_user_achievements(OLD.user_id);
        RETURN OLD;
    END IF;
    PERFORM refresh_user_achievements(NEW.user_id);
    IF TG_OP = 'UPDATE' AND NEW.user_id <> OLD.user_id THEN
        PERFORM refresh_user_achievements(OLD.user_id);
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS zz_refresh_session_achievements_trigger ON pomodoro_sessions;
CREATE TRIGGER zz_refresh_session_achievements_trigger
AFTER INSERT OR UPDATE OR DELETE ON pomodoro_sessions
FOR EACH ROW EXECUTE FUNCTION refresh_changed_user_achievements();

DROP TRIGGER IF EXISTS zz_refresh_task_achievements_trigger ON tasks;
CREATE TRIGGER zz_refresh_task_achievements_trigger
AFTER INSERT OR UPDATE OR DELETE ON tasks
FOR EACH ROW EXECUTE FUNCTION refresh_changed_user_achievements();

SELECT refresh_user_achievements(id) FROM users;


-- Keep migration bookkeeping outside the public tables shown in the ERD.
-- The public view remains writable so an older server can still start.
CREATE SCHEMA IF NOT EXISTS app_internal;
DO $$
BEGIN
    IF to_regclass('app_internal.schema_migrations') IS NULL THEN
        ALTER TABLE public.schema_migrations SET SCHEMA app_internal;
    END IF;
    IF to_regclass('public.schema_migrations') IS NULL THEN
        EXECUTE 'CREATE VIEW public.schema_migrations AS SELECT name, applied_at FROM app_internal.schema_migrations';
    END IF;
END $$;

COMMIT;

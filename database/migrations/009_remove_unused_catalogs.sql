BEGIN;

-- Levels and achievements are calculated from application data. The
-- catalog and unlock tables introduced in 008 are not read by the app.
DROP TRIGGER IF EXISTS zz_refresh_session_achievements_trigger ON pomodoro_sessions;
DROP TRIGGER IF EXISTS zz_refresh_task_achievements_trigger ON tasks;

DROP FUNCTION IF EXISTS refresh_changed_user_achievements();
DROP FUNCTION IF EXISTS refresh_user_achievements(BIGINT);

DROP TABLE IF EXISTS user_achievements;
DROP TABLE IF EXISTS achievements;
DROP TABLE IF EXISTS user_levels;

COMMIT;

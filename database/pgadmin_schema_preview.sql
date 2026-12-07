-- Только для НОВОЙ ПУСТОЙ базы данных и построения ERD в pgAdmin.
-- Создаёт структуру текущей БД без пользовательских данных, триггеров
-- синхронизации и начальных записей.
-- Не использовать как миграцию рабочего приложения.

BEGIN;

CREATE TABLE users (
    id BIGSERIAL PRIMARY KEY,
    username VARCHAR(50) NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    role VARCHAR(20) NOT NULL DEFAULT 'user' CHECK (role IN ('user', 'admin')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    bio VARCHAR(500) NOT NULL DEFAULT '',
    avatar_data TEXT NOT NULL DEFAULT '',
    leaderboard_visible BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE user_settings (
    user_id BIGINT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    work_duration_minutes INTEGER NOT NULL DEFAULT 25 CHECK (work_duration_minutes BETWEEN 1 AND 180),
    short_break_minutes INTEGER NOT NULL DEFAULT 5 CHECK (short_break_minutes BETWEEN 1 AND 60),
    long_break_minutes INTEGER NOT NULL DEFAULT 15 CHECK (long_break_minutes BETWEEN 1 AND 120),
    notifications_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    notification_sound VARCHAR(20) NOT NULL DEFAULT 'classic'
        CHECK (notification_sound IN ('classic', 'soft', 'bell', 'digital')),
    notification_volume INTEGER NOT NULL DEFAULT 70 CHECK (notification_volume BETWEEN 0 AND 100),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE tasks (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    title VARCHAR(200) NOT NULL,
    description TEXT,
    status VARCHAR(20) NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'completed')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,
    deleted_at TIMESTAMPTZ
);

CREATE TABLE pomodoro_sessions (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    task_id BIGINT REFERENCES tasks(id) ON DELETE SET NULL,
    session_type VARCHAR(20) NOT NULL
        CHECK (session_type = 'work'),
    planned_duration_seconds INTEGER NOT NULL CHECK (planned_duration_seconds > 0),
    elapsed_seconds INTEGER NOT NULL DEFAULT 0 CHECK (elapsed_seconds >= 0),
    status VARCHAR(20) NOT NULL DEFAULT 'running'
        CHECK (status IN ('running', 'paused', 'completed', 'cancelled')),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    state_changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ended_at TIMESTAMPTZ
);

CREATE TABLE breaks (
    id BIGINT PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    break_type VARCHAR(20) NOT NULL CHECK (break_type IN ('short_break', 'long_break')),
    planned_duration_seconds INTEGER NOT NULL CHECK (planned_duration_seconds > 0),
    elapsed_seconds INTEGER NOT NULL DEFAULT 0 CHECK (elapsed_seconds >= 0),
    status VARCHAR(20) NOT NULL CHECK (status IN ('running', 'paused', 'completed', 'cancelled')),
    readiness_score SMALLINT CHECK (readiness_score BETWEEN 1 AND 10),
    started_at TIMESTAMPTZ NOT NULL,
    state_changed_at TIMESTAMPTZ NOT NULL,
    ended_at TIMESTAMPTZ
);

CREATE TABLE break_activities (
    break_id BIGINT NOT NULL REFERENCES breaks(id) ON DELETE CASCADE,
    activity_code TEXT NOT NULL
        CHECK (activity_code IN ('water', 'eyes', 'music', 'stretch', 'walk', 'meal')),
    selection_order INTEGER NOT NULL CHECK (selection_order > 0),
    PRIMARY KEY (break_id, activity_code),
    UNIQUE (break_id, selection_order)
);

CREATE TABLE achievements (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    icon TEXT NOT NULL,
    metric_code TEXT NOT NULL
        CHECK (metric_code IN ('completed_pomodoros', 'focus_seconds', 'completed_tasks', 'longest_streak')),
    target_value BIGINT NOT NULL CHECK (target_value > 0)
);

CREATE TABLE user_achievements (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    achievement_id TEXT NOT NULL REFERENCES achievements(id),
    unlocked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, achievement_id)
);

CREATE VIEW session_records AS
SELECT work.id, work.user_id, work.task_id, work.session_type,
       work.planned_duration_seconds, work.elapsed_seconds, work.status,
       ARRAY[]::TEXT[] AS break_activities, NULL::SMALLINT AS readiness_score,
       work.started_at, work.state_changed_at, work.ended_at
FROM pomodoro_sessions AS work
UNION ALL
SELECT break.id, break.user_id, NULL::BIGINT AS task_id, break.break_type AS session_type,
       break.planned_duration_seconds, break.elapsed_seconds, break.status,
       ARRAY(
           SELECT activity.activity_code FROM break_activities AS activity
           WHERE activity.break_id = break.id ORDER BY activity.selection_order
       ) AS break_activities,
       break.readiness_score, break.started_at, break.state_changed_at, break.ended_at
FROM breaks AS break;

COMMIT;

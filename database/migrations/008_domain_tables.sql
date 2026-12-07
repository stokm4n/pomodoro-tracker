BEGIN;

-- Keep pomodoro_sessions as the compatibility write source during the cutover.
-- Its rows are copied into the domain tables below in the same transaction.
CREATE TABLE IF NOT EXISTS work_sessions (
    id BIGINT PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    task_id BIGINT REFERENCES tasks(id) ON DELETE SET NULL,
    planned_duration_seconds INTEGER NOT NULL CHECK (planned_duration_seconds > 0),
    elapsed_seconds INTEGER NOT NULL DEFAULT 0 CHECK (elapsed_seconds >= 0),
    status VARCHAR(20) NOT NULL CHECK (status IN ('running', 'paused', 'completed', 'cancelled')),
    started_at TIMESTAMPTZ NOT NULL,
    state_changed_at TIMESTAMPTZ NOT NULL,
    ended_at TIMESTAMPTZ,
    CONSTRAINT work_sessions_ended_at_check CHECK (
        (status IN ('running', 'paused') AND ended_at IS NULL)
        OR (status IN ('completed', 'cancelled') AND ended_at IS NOT NULL)
    )
);

CREATE TABLE IF NOT EXISTS breaks (
    id BIGINT PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    task_id BIGINT REFERENCES tasks(id) ON DELETE SET NULL,
    break_type VARCHAR(20) NOT NULL CHECK (break_type IN ('short_break', 'long_break')),
    planned_duration_seconds INTEGER NOT NULL CHECK (planned_duration_seconds > 0),
    elapsed_seconds INTEGER NOT NULL DEFAULT 0 CHECK (elapsed_seconds >= 0),
    status VARCHAR(20) NOT NULL CHECK (status IN ('running', 'paused', 'completed', 'cancelled')),
    readiness_score SMALLINT CHECK (readiness_score BETWEEN 1 AND 10),
    started_at TIMESTAMPTZ NOT NULL,
    state_changed_at TIMESTAMPTZ NOT NULL,
    ended_at TIMESTAMPTZ,
    CONSTRAINT breaks_ended_at_check CHECK (
        (status IN ('running', 'paused') AND ended_at IS NULL)
        OR (status IN ('completed', 'cancelled') AND ended_at IS NOT NULL)
    )
);

CREATE TABLE IF NOT EXISTS break_activities (
    break_id BIGINT NOT NULL REFERENCES breaks(id) ON DELETE CASCADE,
    activity_code TEXT NOT NULL CHECK (activity_code IN ('water', 'eyes', 'music', 'stretch', 'walk', 'meal')),
    selection_order INTEGER NOT NULL CHECK (selection_order > 0),
    PRIMARY KEY (break_id, activity_code),
    UNIQUE (break_id, selection_order)
);

CREATE TABLE IF NOT EXISTS user_levels (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    minimum_pomodoros INTEGER NOT NULL UNIQUE CHECK (minimum_pomodoros >= 0),
    avatar TEXT NOT NULL
);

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

CREATE INDEX IF NOT EXISTS work_sessions_user_started_at_idx ON work_sessions(user_id, started_at DESC);
CREATE INDEX IF NOT EXISTS work_sessions_task_id_idx ON work_sessions(task_id);
CREATE INDEX IF NOT EXISTS breaks_user_started_at_idx ON breaks(user_id, started_at DESC);
CREATE INDEX IF NOT EXISTS break_activities_code_idx ON break_activities(activity_code);

INSERT INTO user_levels (id, name, minimum_pomodoros, avatar) VALUES
    ('seed', 'Семечко', 0, '•'),
    ('germ', 'Проросток', 5, '🌱'),
    ('sprout', 'Росток', 15, '🌿'),
    ('seedling', 'Рассада', 30, '🪴'),
    ('strong-bush', 'Крепкий куст', 50, '🌳'),
    ('flowering', 'Цветущий томат', 75, '🌼'),
    ('first-fruit', 'Первый плод', 100, '🍅'),
    ('green-tomato', 'Зелёный томат', 150, '●'),
    ('ripe-tomato', 'Спелый томат', 250, '🍅'),
    ('golden-tomato', 'Золотой томат', 500, '🍅'),
    ('great-harvest', 'Великий урожай', 1000, '🧺')
ON CONFLICT (id) DO NOTHING;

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

INSERT INTO work_sessions (
    id, user_id, task_id, planned_duration_seconds, elapsed_seconds,
    status, started_at, state_changed_at, ended_at
)
SELECT id, user_id, task_id, planned_duration_seconds, elapsed_seconds,
       status, started_at, state_changed_at, ended_at
FROM pomodoro_sessions WHERE session_type = 'work'
ON CONFLICT (id) DO NOTHING;

INSERT INTO breaks (
    id, user_id, task_id, break_type, planned_duration_seconds, elapsed_seconds,
    status, readiness_score, started_at, state_changed_at, ended_at
)
SELECT id, user_id, task_id, session_type, planned_duration_seconds, elapsed_seconds,
       status, readiness_score, started_at, state_changed_at, ended_at
FROM pomodoro_sessions WHERE session_type IN ('short_break', 'long_break')
ON CONFLICT (id) DO NOTHING;

INSERT INTO break_activities (break_id, activity_code, selection_order)
SELECT DISTINCT ON (sessions.id, activity.code)
       sessions.id, activity.code, activity.position::INTEGER
FROM pomodoro_sessions AS sessions
CROSS JOIN LATERAL UNNEST(sessions.break_activities)
    WITH ORDINALITY AS activity(code, position)
WHERE sessions.session_type IN ('short_break', 'long_break')
ORDER BY sessions.id, activity.code, activity.position
ON CONFLICT (break_id, activity_code) DO NOTHING;

-- Mirror every legacy write, including updates from an older app after rollback.
CREATE OR REPLACE FUNCTION sync_session_domain_tables() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        DELETE FROM work_sessions WHERE id = OLD.id;
        DELETE FROM breaks WHERE id = OLD.id;
        RETURN OLD;
    END IF;

    IF NEW.session_type = 'work' THEN
        DELETE FROM breaks WHERE id = NEW.id;
        INSERT INTO work_sessions (
            id, user_id, task_id, planned_duration_seconds, elapsed_seconds,
            status, started_at, state_changed_at, ended_at
        ) VALUES (
            NEW.id, NEW.user_id, NEW.task_id, NEW.planned_duration_seconds,
            NEW.elapsed_seconds, NEW.status, NEW.started_at, NEW.state_changed_at, NEW.ended_at
        ) ON CONFLICT (id) DO UPDATE SET
            user_id = EXCLUDED.user_id,
            task_id = EXCLUDED.task_id,
            planned_duration_seconds = EXCLUDED.planned_duration_seconds,
            elapsed_seconds = EXCLUDED.elapsed_seconds,
            status = EXCLUDED.status,
            started_at = EXCLUDED.started_at,
            state_changed_at = EXCLUDED.state_changed_at,
            ended_at = EXCLUDED.ended_at;
    ELSE
        DELETE FROM work_sessions WHERE id = NEW.id;
        INSERT INTO breaks (
            id, user_id, task_id, break_type, planned_duration_seconds, elapsed_seconds,
            status, readiness_score, started_at, state_changed_at, ended_at
        ) VALUES (
            NEW.id, NEW.user_id, NEW.task_id, NEW.session_type, NEW.planned_duration_seconds,
            NEW.elapsed_seconds, NEW.status, NEW.readiness_score,
            NEW.started_at, NEW.state_changed_at, NEW.ended_at
        ) ON CONFLICT (id) DO UPDATE SET
            user_id = EXCLUDED.user_id,
            task_id = EXCLUDED.task_id,
            break_type = EXCLUDED.break_type,
            planned_duration_seconds = EXCLUDED.planned_duration_seconds,
            elapsed_seconds = EXCLUDED.elapsed_seconds,
            status = EXCLUDED.status,
            readiness_score = EXCLUDED.readiness_score,
            started_at = EXCLUDED.started_at,
            state_changed_at = EXCLUDED.state_changed_at,
            ended_at = EXCLUDED.ended_at;

        IF TG_OP = 'INSERT' OR OLD.break_activities IS DISTINCT FROM NEW.break_activities THEN
            DELETE FROM break_activities WHERE break_id = NEW.id;
            INSERT INTO break_activities (break_id, activity_code, selection_order)
            SELECT DISTINCT ON (activity.code)
                   NEW.id, activity.code, activity.position::INTEGER
            FROM UNNEST(NEW.break_activities) WITH ORDINALITY AS activity(code, position)
            ORDER BY activity.code, activity.position;
        END IF;
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS sync_session_domain_tables_trigger ON pomodoro_sessions;
CREATE TRIGGER sync_session_domain_tables_trigger
AFTER INSERT OR UPDATE OR DELETE ON pomodoro_sessions
FOR EACH ROW EXECUTE FUNCTION sync_session_domain_tables();

-- Preserve the existing session response shape while all reads use the two
-- separate domain tables. The compatibility source is not queried here.
CREATE OR REPLACE VIEW session_records AS
SELECT work.id, work.user_id, work.task_id, 'work'::VARCHAR(20) AS session_type,
       work.planned_duration_seconds, work.elapsed_seconds, work.status,
       ARRAY[]::TEXT[] AS break_activities, NULL::SMALLINT AS readiness_score,
       work.started_at, work.state_changed_at, work.ended_at
FROM work_sessions AS work
UNION ALL
SELECT break.id, break.user_id, break.task_id, break.break_type AS session_type,
       break.planned_duration_seconds, break.elapsed_seconds, break.status,
       ARRAY(
           SELECT activity.activity_code FROM break_activities AS activity
           WHERE activity.break_id = break.id ORDER BY activity.selection_order
       ) AS break_activities,
       break.readiness_score, break.started_at, break.state_changed_at, break.ended_at
FROM breaks AS break;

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

COMMIT;

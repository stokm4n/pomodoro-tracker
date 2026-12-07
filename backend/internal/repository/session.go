package repository

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"pomodoro-tracker/backend/internal/model"
)

var (
	ErrSessionNotFound     = errors.New("session not found")
	ErrActiveSessionExists = errors.New("active session already exists")
	ErrSessionTaskNotFound = errors.New("task not found")
	ErrInvalidSessionState = errors.New("session state does not allow this action")
)

type SessionRepository struct {
	db *pgxpool.Pool
}

func NewSessionRepository(db *pgxpool.Pool) *SessionRepository {
	return &SessionRepository{db: db}
}

func (r *SessionRepository) Start(
	ctx context.Context,
	userID int64,
	taskID *int64,
	sessionType string,
	durationSeconds int,
	breakActivities []string,
) (model.PomodoroSession, error) {
	if sessionType != "work" {
		return r.startBreak(ctx, userID, sessionType, durationSeconds, breakActivities)
	}
	return r.startWork(ctx, userID, taskID, durationSeconds)
}

func (r *SessionRepository) startWork(
	ctx context.Context, userID int64, taskID *int64, durationSeconds int,
) (model.PomodoroSession, error) {
	session, err := scanSession(r.db.QueryRow(
		ctx,
		`INSERT INTO pomodoro_sessions (
			user_id, task_id, session_type, planned_duration_seconds
		)
		SELECT $1, $2::BIGINT, 'work', $3
		WHERE $2::BIGINT IS NULL OR EXISTS (
			SELECT 1 FROM tasks
			WHERE id = $2::BIGINT AND user_id = $1
			  AND status = 'active' AND deleted_at IS NULL
		)
		RETURNING id, user_id, task_id, session_type,
		          planned_duration_seconds, elapsed_seconds, status,
		          ARRAY[]::TEXT[], NULL::SMALLINT,
		          started_at, state_changed_at, ended_at`,
		userID, taskID, durationSeconds,
	))
	return mapStartResult(session, err)
}

func (r *SessionRepository) startBreak(
	ctx context.Context, userID int64,
	sessionType string, durationSeconds int, breakActivities []string,
) (model.PomodoroSession, error) {
	session, err := scanSession(r.db.QueryRow(
		ctx,
		`WITH inserted AS (
			INSERT INTO breaks (user_id, break_type, planned_duration_seconds)
			VALUES ($1, $2, $3)
			RETURNING id, user_id, break_type,
			          planned_duration_seconds, elapsed_seconds, status,
			          readiness_score, started_at, state_changed_at, ended_at
		), activities AS (
			INSERT INTO break_activities (break_id, activity_code, selection_order)
			SELECT inserted.id, activity.code, activity.position::INTEGER
			FROM inserted
			CROSS JOIN UNNEST($4::TEXT[]) WITH ORDINALITY AS activity(code, position)
			RETURNING activity_code, selection_order
		)
		SELECT inserted.id, inserted.user_id, NULL::BIGINT, inserted.break_type,
		       inserted.planned_duration_seconds, inserted.elapsed_seconds,
		       inserted.status,
		       ARRAY(SELECT activity_code FROM activities ORDER BY selection_order),
		       inserted.readiness_score, inserted.started_at,
		       inserted.state_changed_at, inserted.ended_at
		FROM inserted`,
		userID, sessionType, durationSeconds, breakActivities,
	))
	return mapStartResult(session, err)
}

func mapStartResult(session model.PomodoroSession, err error) (model.PomodoroSession, error) {
	if errors.Is(err, pgx.ErrNoRows) || errors.Is(err, ErrSessionNotFound) {
		return model.PomodoroSession{}, ErrSessionTaskNotFound
	}
	var databaseError *pgconn.PgError
	if errors.As(err, &databaseError) && databaseError.Code == "23505" {
		return model.PomodoroSession{}, ErrActiveSessionExists
	}
	if err != nil {
		return model.PomodoroSession{}, fmt.Errorf("insert session: %w", err)
	}
	return session, nil
}

func (r *SessionRepository) GetCurrent(
	ctx context.Context,
	userID int64,
) (model.PomodoroSession, error) {
	return scanSession(r.db.QueryRow(
		ctx,
		`SELECT id, user_id, task_id, session_type,
		        planned_duration_seconds, elapsed_seconds, status,
		        break_activities, readiness_score,
		        started_at, state_changed_at, ended_at
		 FROM session_records
		 WHERE user_id = $1 AND status IN ('running', 'paused')`,
		userID,
	))
}

func (r *SessionRepository) ListHistory(
	ctx context.Context,
	userID int64,
) ([]model.SessionHistoryItem, error) {
	rows, err := r.db.Query(
		ctx,
		`SELECT sessions.id, sessions.task_id, tasks.title,
		        sessions.session_type, sessions.planned_duration_seconds,
		        sessions.elapsed_seconds, sessions.status,
		        sessions.break_activities, sessions.readiness_score,
		        sessions.started_at, sessions.ended_at
		 FROM session_records AS sessions
		 LEFT JOIN tasks ON tasks.id = sessions.task_id
		 WHERE sessions.user_id = $1
		   AND sessions.status IN ('completed', 'cancelled')
		 ORDER BY sessions.ended_at DESC, sessions.id DESC
		 LIMIT 200`,
		userID,
	)
	if err != nil {
		return nil, fmt.Errorf("select session history: %w", err)
	}
	defer rows.Close()

	history, err := pgx.CollectRows(rows, pgx.RowToStructByPos[model.SessionHistoryItem])
	if err != nil {
		return nil, fmt.Errorf("collect session history: %w", err)
	}
	return history, nil
}

func (r *SessionRepository) Pause(
	ctx context.Context,
	userID int64,
	sessionID int64,
) (model.PomodoroSession, error) {
	return r.changeState(ctx, userID, sessionID, "pause")
}

func (r *SessionRepository) Resume(
	ctx context.Context,
	userID int64,
	sessionID int64,
) (model.PomodoroSession, error) {
	return r.changeState(ctx, userID, sessionID, "resume")
}

func (r *SessionRepository) Complete(
	ctx context.Context,
	userID int64,
	sessionID int64,
) (model.PomodoroSession, error) {
	return r.changeState(ctx, userID, sessionID, "complete")
}

func (r *SessionRepository) Cancel(
	ctx context.Context,
	userID int64,
	sessionID int64,
) (model.PomodoroSession, error) {
	return r.changeState(ctx, userID, sessionID, "cancel")
}

func (r *SessionRepository) SaveReadiness(
	ctx context.Context,
	userID int64,
	sessionID int64,
	score int,
) (model.PomodoroSession, error) {
	return scanSession(r.db.QueryRow(
		ctx,
		`UPDATE breaks AS session
		 SET readiness_score = $3
		 WHERE id = $1
		   AND user_id = $2
		   AND status = 'completed'
		 RETURNING session.id, session.user_id, NULL::BIGINT,
		           session.break_type, session.planned_duration_seconds,
		           session.elapsed_seconds, session.status,
		           ARRAY(SELECT activity_code FROM break_activities
		                 WHERE break_id = session.id ORDER BY selection_order),
		           session.readiness_score, session.started_at,
		           session.state_changed_at, session.ended_at`,
		sessionID,
		userID,
		score,
	))
}

func (r *SessionRepository) CountCompletedWork(
	ctx context.Context,
	userID int64,
	cycleStartedAt time.Time,
) (int, error) {
	var count int
	err := r.db.QueryRow(
		ctx,
		`SELECT COUNT(*)
		 FROM pomodoro_sessions
		 WHERE user_id = $1
		   AND session_type = 'work'
		   AND status = 'completed'
		   AND elapsed_seconds >= planned_duration_seconds
		   AND ended_at >= $2`,
		userID,
		cycleStartedAt,
	).Scan(&count)
	if err != nil {
		return 0, fmt.Errorf("count completed work sessions: %w", err)
	}
	return count, nil
}

func (r *SessionRepository) changeState(
	ctx context.Context,
	userID int64,
	sessionID int64,
	action string,
) (model.PomodoroSession, error) {
	var assignment, allowedStatus string
	switch action {
	case "pause":
		assignment = `elapsed_seconds = LEAST(
		         planned_duration_seconds,
		         elapsed_seconds + GREATEST(
		             0, FLOOR(EXTRACT(EPOCH FROM (NOW() - state_changed_at)))::INTEGER
		         )
		     ),
		     status = 'paused', state_changed_at = NOW()`
		allowedStatus = "status = 'running'"
	case "resume":
		assignment = `status = 'running', state_changed_at = NOW()`
		allowedStatus = "status = 'paused'"
	case "complete", "cancel":
		status := "completed"
		if action == "cancel" {
			status = "cancelled"
		}
		assignment = fmt.Sprintf(`elapsed_seconds = LEAST(
		         planned_duration_seconds,
		         elapsed_seconds + CASE WHEN status = 'running' THEN GREATEST(
		             0, FLOOR(EXTRACT(EPOCH FROM (NOW() - state_changed_at)))::INTEGER
		         ) ELSE 0 END
		     ),
		     status = '%s', state_changed_at = NOW(), ended_at = NOW()`, status)
		allowedStatus = "status IN ('running', 'paused')"
	default:
		return model.PomodoroSession{}, ErrInvalidSessionState
	}

	workQuery := fmt.Sprintf(`UPDATE pomodoro_sessions AS session
		SET %s
		WHERE id = $1 AND user_id = $2 AND %s
		RETURNING session.id, session.user_id, session.task_id,
		          session.session_type, session.planned_duration_seconds,
		          session.elapsed_seconds, session.status,
		          ARRAY[]::TEXT[], NULL::SMALLINT,
		          session.started_at, session.state_changed_at, session.ended_at`,
		assignment, allowedStatus)
	breakQuery := fmt.Sprintf(`UPDATE breaks AS session
		SET %s
		WHERE id = $1 AND user_id = $2 AND %s
		RETURNING session.id, session.user_id, NULL::BIGINT,
		          session.break_type, session.planned_duration_seconds,
		          session.elapsed_seconds, session.status,
		          ARRAY(SELECT activity_code FROM break_activities
		                WHERE break_id = session.id ORDER BY selection_order),
		          session.readiness_score, session.started_at,
		          session.state_changed_at, session.ended_at`,
		assignment, allowedStatus)

	session, err := scanSession(r.db.QueryRow(ctx, workQuery, sessionID, userID))
	if errors.Is(err, ErrSessionNotFound) {
		session, err = scanSession(r.db.QueryRow(ctx, breakQuery, sessionID, userID))
	}
	if errors.Is(err, ErrSessionNotFound) {
		return model.PomodoroSession{}, ErrInvalidSessionState
	}
	if err != nil {
		return model.PomodoroSession{}, fmt.Errorf("%s session: %w", action, err)
	}
	return session, nil
}

type sessionRow interface {
	Scan(...any) error
}

func scanSession(row sessionRow) (model.PomodoroSession, error) {
	var session model.PomodoroSession
	err := row.Scan(
		&session.ID,
		&session.UserID,
		&session.TaskID,
		&session.SessionType,
		&session.PlannedDurationSeconds,
		&session.ElapsedSeconds,
		&session.Status,
		&session.BreakActivities,
		&session.ReadinessScore,
		&session.StartedAt,
		&session.StateChangedAt,
		&session.EndedAt,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return model.PomodoroSession{}, ErrSessionNotFound
	}
	if err != nil {
		return model.PomodoroSession{}, fmt.Errorf("scan session: %w", err)
	}
	return session, nil
}

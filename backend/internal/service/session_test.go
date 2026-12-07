package service

import (
	"context"
	"errors"
	"testing"
	"time"

	"pomodoro-tracker/backend/internal/model"
	"pomodoro-tracker/backend/internal/repository"
)

type sessionRepositoryStub struct {
	startedType       string
	startedDuration   int
	startedActivities []string
	startResult       model.PomodoroSession
	currentResult     model.PomodoroSession
	currentErr        error
	completeResult    model.PomodoroSession
	completedWork     int
	countStartedAt    time.Time
	cancelledSession  int64
}

func (r *sessionRepositoryStub) Start(
	_ context.Context,
	_ int64,
	_ *int64,
	sessionType string,
	duration int,
	activities []string,
) (model.PomodoroSession, error) {
	r.startedType = sessionType
	r.startedDuration = duration
	r.startedActivities = activities
	return r.startResult, nil
}

func (r *sessionRepositoryStub) GetCurrent(context.Context, int64) (model.PomodoroSession, error) {
	return r.currentResult, r.currentErr
}

func (r *sessionRepositoryStub) ListHistory(context.Context, int64) ([]model.SessionHistoryItem, error) {
	return nil, nil
}

func (r *sessionRepositoryStub) Pause(context.Context, int64, int64) (model.PomodoroSession, error) {
	return model.PomodoroSession{}, nil
}

func (r *sessionRepositoryStub) Resume(context.Context, int64, int64) (model.PomodoroSession, error) {
	return model.PomodoroSession{}, nil
}

func (r *sessionRepositoryStub) Complete(context.Context, int64, int64) (model.PomodoroSession, error) {
	return r.completeResult, nil
}

func (r *sessionRepositoryStub) CountCompletedWork(_ context.Context, _ int64, cycleStartedAt time.Time) (int, error) {
	r.countStartedAt = cycleStartedAt
	return r.completedWork, nil
}

func (r *sessionRepositoryStub) Cancel(_ context.Context, _ int64, sessionID int64) (model.PomodoroSession, error) {
	r.cancelledSession = sessionID
	return model.PomodoroSession{ID: sessionID, Status: "cancelled"}, nil
}

func (r *sessionRepositoryStub) SaveReadiness(
	context.Context,
	int64,
	int64,
	int,
) (model.PomodoroSession, error) {
	return model.PomodoroSession{}, nil
}

type sessionSettingsStub struct {
	settings model.Settings
}

func (r *sessionSettingsStub) GetByUser(context.Context, int64) (model.Settings, error) {
	return r.settings, nil
}

func TestSessionStartUsesConfiguredDuration(t *testing.T) {
	repositoryStub := &sessionRepositoryStub{
		startResult: model.PomodoroSession{
			SessionType:            "short_break",
			PlannedDurationSeconds: 600,
		},
	}
	settingsStub := &sessionSettingsStub{settings: model.Settings{
		WorkDurationMinutes: 50,
		ShortBreakMinutes:   10,
		LongBreakMinutes:    25,
	}}
	sessions := NewSessionService(repositoryStub, settingsStub)

	_, err := sessions.Start(context.Background(), 7, nil, "short_break", []string{"water", "eyes"})
	if err != nil {
		t.Fatalf("Start() returned an error: %v", err)
	}
	if repositoryStub.startedType != "short_break" || repositoryStub.startedDuration != 600 {
		t.Fatalf("unexpected start arguments: %s, %d", repositoryStub.startedType, repositoryStub.startedDuration)
	}
}

func TestSessionStartRejectsInvalidType(t *testing.T) {
	sessions := NewSessionService(&sessionRepositoryStub{}, &sessionSettingsStub{})

	_, err := sessions.Start(context.Background(), 1, nil, "unknown", nil)
	if !errors.Is(err, ErrInvalidSessionType) {
		t.Fatalf("expected ErrInvalidSessionType, got %v", err)
	}
}

func TestSessionStartFiltersDuplicateBreakActivities(t *testing.T) {
	repositoryStub := &sessionRepositoryStub{}
	settingsStub := &sessionSettingsStub{settings: model.Settings{ShortBreakMinutes: 5}}
	sessions := NewSessionService(repositoryStub, settingsStub)

	_, err := sessions.Start(
		context.Background(),
		1,
		nil,
		"short_break",
		[]string{"water", "eyes", "water"},
	)
	if err != nil {
		t.Fatalf("Start() returned an error: %v", err)
	}
	if len(repositoryStub.startedActivities) != 2 {
		t.Fatalf("expected two unique activities, got %v", repositoryStub.startedActivities)
	}
}

func TestSessionStartRejectsActivityThatDoesNotFitBreak(t *testing.T) {
	sessions := NewSessionService(
		&sessionRepositoryStub{},
		&sessionSettingsStub{settings: model.Settings{ShortBreakMinutes: 5}},
	)

	_, err := sessions.Start(
		context.Background(),
		1,
		nil,
		"short_break",
		[]string{"walk"},
	)
	if !errors.Is(err, ErrInvalidBreakActivity) {
		t.Fatalf("expected ErrInvalidBreakActivity, got %v", err)
	}
}

func TestSessionCurrentCalculatesRunningTime(t *testing.T) {
	now := time.Date(2026, time.October, 16, 12, 0, 20, 0, time.UTC)
	repositoryStub := &sessionRepositoryStub{currentResult: model.PomodoroSession{
		PlannedDurationSeconds: 1500,
		ElapsedSeconds:         120,
		Status:                 "running",
		StartedAt:              now.Add(-2 * time.Minute),
		StateChangedAt:         now.Add(-20 * time.Second),
	}}
	sessions := NewSessionService(repositoryStub, &sessionSettingsStub{})
	sessions.now = func() time.Time { return now }

	result, err := sessions.Current(context.Background(), 1)
	if err != nil {
		t.Fatalf("Current() returned an error: %v", err)
	}
	if result.ElapsedSeconds != 140 || result.RemainingSeconds != 1360 {
		t.Fatalf("unexpected timer values: elapsed=%d remaining=%d", result.ElapsedSeconds, result.RemainingSeconds)
	}
}

func TestSessionCurrentCancelsTimerFromPreviousPomodoroDay(t *testing.T) {
	now := time.Date(2026, time.December, 2, 10, 0, 0, 0, moscowLocation)
	repositoryStub := &sessionRepositoryStub{currentResult: model.PomodoroSession{
		ID:        42,
		Status:    "paused",
		StartedAt: time.Date(2026, time.December, 1, 23, 0, 0, 0, moscowLocation),
	}}
	sessions := NewSessionService(repositoryStub, &sessionSettingsStub{})
	sessions.now = func() time.Time { return now }

	_, err := sessions.Current(context.Background(), 1)
	if !errors.Is(err, ErrSessionNotFound) {
		t.Fatalf("expected ErrSessionNotFound, got %v", err)
	}
	if repositoryStub.cancelledSession != 42 {
		t.Fatalf("expected session 42 to be cancelled, got %d", repositoryStub.cancelledSession)
	}
}

func TestSessionCurrentMapsNotFound(t *testing.T) {
	repositoryStub := &sessionRepositoryStub{currentErr: repository.ErrSessionNotFound}
	sessions := NewSessionService(repositoryStub, &sessionSettingsStub{})

	_, err := sessions.Current(context.Background(), 1)
	if !errors.Is(err, ErrSessionNotFound) {
		t.Fatalf("expected ErrSessionNotFound, got %v", err)
	}
}

func TestSessionCompleteSelectsShortBreak(t *testing.T) {
	repositoryStub := &sessionRepositoryStub{
		completeResult: model.PomodoroSession{
			SessionType: "work", Status: "completed",
			PlannedDurationSeconds: 1500, ElapsedSeconds: 1500,
		},
		completedWork: 3,
	}
	sessions := NewSessionService(repositoryStub, &sessionSettingsStub{})

	result, err := sessions.Complete(context.Background(), 1, 10)
	if err != nil {
		t.Fatalf("Complete() returned an error: %v", err)
	}
	if result.NextSessionType != "short_break" {
		t.Fatalf("expected short_break, got %s", result.NextSessionType)
	}
}

func TestSessionCompleteSelectsLongBreakAfterFourthWork(t *testing.T) {
	repositoryStub := &sessionRepositoryStub{
		completeResult: model.PomodoroSession{
			SessionType: "work", Status: "completed",
			PlannedDurationSeconds: 1500, ElapsedSeconds: 1500,
		},
		completedWork: 4,
	}
	sessions := NewSessionService(repositoryStub, &sessionSettingsStub{})

	result, err := sessions.Complete(context.Background(), 1, 10)
	if err != nil {
		t.Fatalf("Complete() returned an error: %v", err)
	}
	if result.NextSessionType != "long_break" {
		t.Fatalf("expected long_break, got %s", result.NextSessionType)
	}
}

func TestSessionCompleteCountsWorkFromFourAM(t *testing.T) {
	now := time.Date(2026, time.November, 29, 2, 30, 0, 0, moscowLocation)
	repositoryStub := &sessionRepositoryStub{
		completeResult: model.PomodoroSession{
			SessionType: "work", Status: "completed",
			PlannedDurationSeconds: 1500, ElapsedSeconds: 1500,
		},
		completedWork: 1,
	}
	sessions := NewSessionService(repositoryStub, &sessionSettingsStub{})
	sessions.now = func() time.Time { return now }

	_, err := sessions.Complete(context.Background(), 1, 10)
	if err != nil {
		t.Fatalf("Complete() returned an error: %v", err)
	}
	want := time.Date(2026, time.November, 28, 4, 0, 0, 0, moscowLocation)
	if !repositoryStub.countStartedAt.Equal(want) {
		t.Fatalf("expected cycle to start at %v, got %v", want, repositoryStub.countStartedAt)
	}
}

func TestPomodoroCycleStartsAtFourAM(t *testing.T) {
	tests := []struct {
		name string
		now  time.Time
		want time.Time
	}{
		{
			name: "before reset belongs to previous day",
			now:  time.Date(2026, time.November, 29, 3, 59, 59, 0, moscowLocation),
			want: time.Date(2026, time.November, 28, 4, 0, 0, 0, moscowLocation),
		},
		{
			name: "at reset starts a new day",
			now:  time.Date(2026, time.November, 29, 4, 0, 0, 0, moscowLocation),
			want: time.Date(2026, time.November, 29, 4, 0, 0, 0, moscowLocation),
		},
	}

	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if got := pomodoroCycleStart(test.now); !got.Equal(test.want) {
				t.Fatalf("expected %v, got %v", test.want, got)
			}
		})
	}
}

func TestSessionCompleteEarlyDoesNotSelectLongBreak(t *testing.T) {
	repositoryStub := &sessionRepositoryStub{
		completeResult: model.PomodoroSession{
			SessionType: "work", Status: "completed",
			PlannedDurationSeconds: 1500, ElapsedSeconds: 60,
		},
		completedWork: 4,
	}
	sessions := NewSessionService(repositoryStub, &sessionSettingsStub{})

	result, err := sessions.Complete(context.Background(), 1, 10)
	if err != nil {
		t.Fatalf("Complete() returned an error: %v", err)
	}
	if result.NextSessionType != "short_break" {
		t.Fatalf("expected short_break, got %s", result.NextSessionType)
	}
}

func TestSessionCompleteBreakReturnsToWork(t *testing.T) {
	repositoryStub := &sessionRepositoryStub{
		completeResult: model.PomodoroSession{SessionType: "short_break", Status: "completed"},
	}
	sessions := NewSessionService(repositoryStub, &sessionSettingsStub{})

	result, err := sessions.Complete(context.Background(), 1, 10)
	if err != nil {
		t.Fatalf("Complete() returned an error: %v", err)
	}
	if result.NextSessionType != "work" {
		t.Fatalf("expected work, got %s", result.NextSessionType)
	}
}

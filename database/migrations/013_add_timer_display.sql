ALTER TABLE user_settings
    ADD COLUMN timer_display TEXT NOT NULL DEFAULT 'classic'
        CHECK (timer_display IN ('classic', 'growth'));

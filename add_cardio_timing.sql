-- Cardio "Cuándo realizar" (2026-12-06).
-- athletes.cardio_timing holds either a preset key (pre_entreno,
-- post_entreno, en_ayunas) or, for "Otro", the trainer's free text. The app
-- tells them apart by the key set, so no second column is needed.
-- cardio_activity likewise holds a preset name or the custom "Otro" text.
ALTER TABLE public.athletes
  ADD COLUMN IF NOT EXISTS cardio_timing text;

ALTER TABLE public.athletes
  DROP CONSTRAINT IF EXISTS athletes_cardio_timing_len,
  ADD CONSTRAINT athletes_cardio_timing_len
    CHECK (cardio_timing IS NULL OR char_length(cardio_timing) <= 120);

-- Cardio is trainer-prescribed. athletes_update lets a student update their own
-- row, so reject any change to cardio_* from a student session (same pattern as
-- guard_athlete_billing_columns). Service-role calls have no auth.uid() ->
-- get_role() is NULL -> allowed. Separate function/trigger so it cannot clash
-- with other redefinitions of the billing guard.
CREATE OR REPLACE FUNCTION private.guard_athlete_cardio_columns()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF (SELECT private.get_role()) = 'student' AND (
       NEW.cardio_description IS DISTINCT FROM OLD.cardio_description
    OR NEW.cardio_days        IS DISTINCT FROM OLD.cardio_days
    OR NEW.cardio_activity    IS DISTINCT FROM OLD.cardio_activity
    OR NEW.cardio_duration    IS DISTINCT FROM OLD.cardio_duration
    OR NEW.cardio_level       IS DISTINCT FROM OLD.cardio_level
    OR NEW.cardio_note        IS DISTINCT FROM OLD.cardio_note
    OR NEW.cardio_timing      IS DISTINCT FROM OLD.cardio_timing
  ) THEN
    RAISE EXCEPTION 'students cannot change cardio fields';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_athlete_cardio_columns ON public.athletes;
CREATE TRIGGER trg_guard_athlete_cardio_columns
  BEFORE UPDATE ON public.athletes
  FOR EACH ROW EXECUTE FUNCTION private.guard_athlete_cardio_columns();

-- Feature gate for the trainer "Planificaciones" screen (hidden from regular
-- trainers while it is under development). Value = JSON array of lowercase
-- trainer emails allowed to see it. Admin-managed (app_settings RLS: admin
-- write, authenticated read). Add Alan's email, e.g.:
--   UPDATE public.app_settings SET value = '["alan@example.com"]'::jsonb
--   WHERE key = 'plannings_allowed_emails';
INSERT INTO public.app_settings (key, value)
VALUES ('plannings_allowed_emails', '[]'::jsonb)
ON CONFLICT (key) DO NOTHING;

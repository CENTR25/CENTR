-- Per-student check-in schedule (trainer-controlled).
--
-- Due dates are anchor + k * interval. When checkin_anchor_date is NULL the
-- anchor is the athlete's registration date (athletes.created_at), i.e. the
-- schedule is assigned automatically on registration. The trainer setting a
-- date re-anchors the whole cycle; changing the interval keeps the anchor.
-- The due-date rule itself lives in the client (lib/core/utils/check_in_schedule.dart).

ALTER TABLE public.athletes
  ADD COLUMN IF NOT EXISTS checkin_interval_days integer NOT NULL DEFAULT 30,
  ADD COLUMN IF NOT EXISTS checkin_anchor_date date;

ALTER TABLE public.athletes
  DROP CONSTRAINT IF EXISTS athletes_checkin_interval_days_check,
  ADD CONSTRAINT athletes_checkin_interval_days_check
    CHECK (checkin_interval_days BETWEEN 1 AND 90);

-- Extend the existing student guard (body based on the LIVE definition as of
-- 2026-12-01) so a student cannot move their own check-in schedule either.
-- Service-role calls have no auth.uid() -> get_role() is NULL -> allowed.
CREATE OR REPLACE FUNCTION private.guard_athlete_billing_columns()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF (SELECT private.get_role()) = 'student' AND (
       NEW.access_blocked  IS DISTINCT FROM OLD.access_blocked
    OR NEW.blocked_at      IS DISTINCT FROM OLD.blocked_at
    OR NEW.block_reason    IS DISTINCT FROM OLD.block_reason
    OR NEW.next_renewal_date IS DISTINCT FROM OLD.next_renewal_date
    OR NEW.monthly_fee     IS DISTINCT FROM OLD.monthly_fee
    OR NEW.checkin_interval_days IS DISTINCT FROM OLD.checkin_interval_days
    OR NEW.checkin_anchor_date   IS DISTINCT FROM OLD.checkin_anchor_date
  ) THEN
    RAISE EXCEPTION 'students cannot change billing or check-in schedule fields';
  END IF;
  RETURN NEW;
END;
$$;

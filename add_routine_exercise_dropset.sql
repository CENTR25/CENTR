-- Dropset marker on a routine exercise (Alan, Dec 2026). One dropset per
-- exercise: dropset_set = 1-based series that gets it, dropset_drops = how
-- many weight drops. Drops are NOT logged; the student only sees a reminder.
-- Both NULL = no dropset.
ALTER TABLE public.routine_exercises
  ADD COLUMN IF NOT EXISTS dropset_set integer,
  ADD COLUMN IF NOT EXISTS dropset_drops integer;

ALTER TABLE public.routine_exercises
  DROP CONSTRAINT IF EXISTS routine_exercises_dropset_check;
ALTER TABLE public.routine_exercises
  ADD CONSTRAINT routine_exercises_dropset_check CHECK (
    (dropset_set IS NULL AND dropset_drops IS NULL)
    OR (dropset_set IS NOT NULL AND dropset_drops IS NOT NULL
        AND dropset_set BETWEEN 1 AND 50
        AND dropset_drops BETWEEN 1 AND 5)
  );

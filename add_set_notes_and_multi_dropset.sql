-- Alan QA, Dec 2026:
--  A) Optional per-set student notes on a workout session.
--  B) A dropset can sit on more than one series (e.g. series 2 and 3).
--
-- Grants: workout_sessions and routine_exercises use TABLE-level grants for
-- `authenticated` (no column-level INSERT/UPDATE grants as of 2026-12-18), so
-- the new columns are writable without extra GRANTs; RLS stays as is
-- (students INSERT their own sessions, trainers/admins UPDATE; trainers own
-- their routine_exercises). No SQL function copies routine_exercises rows
-- (checked pg_proc 2026-12-18): routine duplication is done client-side in
-- TrainerService._copyRoutineChildren, which copies the new column.

-- ---------------------------------------------------------------------------
-- A) workout_sessions.set_notes — same shape as set_logs:
--    {"<exercise_id>": {"<set number>": "note"}}, each note <= 500 chars.
-- ---------------------------------------------------------------------------
ALTER TABLE public.workout_sessions
  ADD COLUMN IF NOT EXISTS set_notes jsonb;

CREATE OR REPLACE FUNCTION private.set_notes_valid(p jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT p IS NULL OR (
    jsonb_typeof(p) = 'object'
    AND NOT EXISTS (
      SELECT 1
      FROM jsonb_each(p) AS e
      WHERE CASE
        WHEN jsonb_typeof(e.value) <> 'object' THEN true
        ELSE EXISTS (
          SELECT 1
          FROM jsonb_each(e.value) AS n
          WHERE jsonb_typeof(n.value) <> 'string'
             OR char_length(n.value #>> '{}') > 500
        )
      END
    )
  );
$$;

ALTER TABLE public.workout_sessions
  DROP CONSTRAINT IF EXISTS workout_sessions_set_notes_check;
ALTER TABLE public.workout_sessions
  ADD CONSTRAINT workout_sessions_set_notes_check
  CHECK (private.set_notes_valid(set_notes));

-- ---------------------------------------------------------------------------
-- B) routine_exercises.dropset_sets — every series carrying the dropset.
--    dropset_set stays = lowest series so older app versions keep working.
-- ---------------------------------------------------------------------------
ALTER TABLE public.routine_exercises
  ADD COLUMN IF NOT EXISTS dropset_sets integer[];

-- Backfill single-series dropsets.
UPDATE public.routine_exercises
   SET dropset_sets = ARRAY[dropset_set]
 WHERE dropset_set IS NOT NULL
   AND dropset_sets IS NULL;

-- Keep both columns consistent whichever app version writes:
--  * no dropset (dropset_set NULL)            -> dropset_sets NULL
--  * an older client changes only dropset_set  -> dropset_sets = [dropset_set]
--  * dropset_sets given                        -> sorted/deduped, and
--                                                 dropset_set = its lowest
--  * dropset_sets missing/empty                -> [dropset_set]
CREATE OR REPLACE FUNCTION private.routine_exercises_sync_dropset_sets()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.dropset_set IS NULL AND (NEW.dropset_sets IS NULL OR TG_OP = 'UPDATE'
      AND NEW.dropset_sets IS NOT DISTINCT FROM OLD.dropset_sets) THEN
    NEW.dropset_sets := NULL;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE'
     AND NEW.dropset_set IS DISTINCT FROM OLD.dropset_set
     AND NEW.dropset_sets IS NOT DISTINCT FROM OLD.dropset_sets THEN
    NEW.dropset_sets := NULL;
  END IF;

  IF NEW.dropset_sets IS NULL OR cardinality(NEW.dropset_sets) = 0 THEN
    NEW.dropset_sets := CASE WHEN NEW.dropset_set IS NULL THEN NULL
                             ELSE ARRAY[NEW.dropset_set] END;
  ELSE
    NEW.dropset_sets := ARRAY(
      SELECT DISTINCT s FROM unnest(NEW.dropset_sets) AS s
      WHERE s IS NOT NULL ORDER BY s
    );
    NEW.dropset_set := NEW.dropset_sets[1];
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS routine_exercises_sync_dropset_sets
  ON public.routine_exercises;
CREATE TRIGGER routine_exercises_sync_dropset_sets
  BEFORE INSERT OR UPDATE OF dropset_set, dropset_sets, dropset_drops
  ON public.routine_exercises
  FOR EACH ROW
  EXECUTE FUNCTION private.routine_exercises_sync_dropset_sets();

ALTER TABLE public.routine_exercises
  DROP CONSTRAINT IF EXISTS routine_exercises_dropset_sets_check;
ALTER TABLE public.routine_exercises
  ADD CONSTRAINT routine_exercises_dropset_sets_check CHECK (
    (dropset_sets IS NULL AND dropset_set IS NULL)
    OR (dropset_sets IS NOT NULL AND dropset_set IS NOT NULL
        AND cardinality(dropset_sets) BETWEEN 1 AND 50
        AND array_position(dropset_sets, NULL) IS NULL
        AND 1 <= ALL (dropset_sets)
        AND 50 >= ALL (dropset_sets)
        AND dropset_set = dropset_sets[1])
  );

-- Trainer-private affiliated brands.
-- trainer_id NULL = global PRGS brand (admin-managed). trainer_id set = private
-- brand owned by that trainer, visible only to that trainer's students.

ALTER TABLE public.affiliated_brands
  ADD COLUMN IF NOT EXISTS trainer_id uuid
  REFERENCES public.trainers(id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS affiliated_brands_trainer_id_idx
  ON public.affiliated_brands (trainer_id);

-- Caller's trainers.id (NULL for non-trainers). SECURITY DEFINER so the
-- policy does not depend on the caller's RLS on trainers; scoped to auth.uid().
CREATE OR REPLACE FUNCTION private.my_trainer_id()
RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT t.id FROM public.trainers t WHERE t.user_id = (SELECT auth.uid()) LIMIT 1;
$$;

-- Caller's athlete's trainer (NULL for non-students).
CREATE OR REPLACE FUNCTION private.my_athlete_trainer_id()
RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT a.trainer_id FROM public.athletes a WHERE a.user_id = (SELECT auth.uid()) LIMIT 1;
$$;

REVOKE ALL ON FUNCTION private.my_trainer_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.my_athlete_trainer_id() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.my_trainer_id() TO authenticated;
GRANT EXECUTE ON FUNCTION private.my_athlete_trainer_id() TO authenticated;

-- SELECT: globals (active) | admin | owner trainer (own, any state) |
-- students of the owner trainer (active only).
DROP POLICY IF EXISTS affiliated_brands_select ON public.affiliated_brands;
CREATE POLICY affiliated_brands_select ON public.affiliated_brands
  FOR SELECT TO authenticated
  USING (
    (trainer_id IS NULL AND is_active = true)
    OR (SELECT private.get_role()) = 'admin'
    OR (trainer_id IS NOT NULL AND trainer_id = (SELECT private.my_trainer_id()))
    OR (trainer_id IS NOT NULL AND is_active = true
        AND trainer_id = (SELECT private.my_athlete_trainer_id()))
  );

-- Trainer write access: only rows owned by themselves; trainer_id can never be
-- NULL (global) or another trainer's id.
DROP POLICY IF EXISTS affiliated_brands_trainer_insert ON public.affiliated_brands;
CREATE POLICY affiliated_brands_trainer_insert ON public.affiliated_brands
  FOR INSERT TO authenticated
  WITH CHECK (
    trainer_id IS NOT NULL
    AND trainer_id = (SELECT private.my_trainer_id())
  );

DROP POLICY IF EXISTS affiliated_brands_trainer_update ON public.affiliated_brands;
CREATE POLICY affiliated_brands_trainer_update ON public.affiliated_brands
  FOR UPDATE TO authenticated
  USING (
    trainer_id IS NOT NULL
    AND trainer_id = (SELECT private.my_trainer_id())
  )
  WITH CHECK (
    trainer_id IS NOT NULL
    AND trainer_id = (SELECT private.my_trainer_id())
  );

DROP POLICY IF EXISTS affiliated_brands_trainer_delete ON public.affiliated_brands;
CREATE POLICY affiliated_brands_trainer_delete ON public.affiliated_brands
  FOR DELETE TO authenticated
  USING (
    trainer_id IS NOT NULL
    AND trainer_id = (SELECT private.my_trainer_id())
  );

-- Storage: trainers can already upload to the exercise-media bucket (existing
-- "Trainers can upload exercise media" policy); the app writes private logos to
-- brand_logos/trainer_<auth uid>/..., no new storage policy required.

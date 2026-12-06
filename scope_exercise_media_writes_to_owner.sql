-- exercise-media bucket: scope overwrite/delete to the object's uploader.
-- Before: any trainer could UPDATE or DELETE any object in the bucket (other
-- trainers' brand logos, exercise media, meal photos...), and any authenticated
-- user could UPDATE any check-in photo. Storage sets owner_id = auth.uid() on
-- upload, so ownership is the natural key. Every app upload uses a fresh
-- timestamped path, so legitimate flows never need to touch another user's
-- object. Admin keeps its existing "admin update exercise-media" policy.
-- Seeded objects (owner_id NULL) become read-only for non-admins.

DROP POLICY IF EXISTS "Trainers can delete their own media" ON storage.objects;
CREATE POLICY "Trainers can delete their own media" ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id = 'exercise-media'
    AND owner_id = (SELECT auth.uid())::text
    AND (SELECT auth.uid()) IN (SELECT user_id FROM public.trainers)
  );

DROP POLICY IF EXISTS "Trainers can update their media" ON storage.objects;
CREATE POLICY "Trainers can update their media" ON storage.objects
  FOR UPDATE TO authenticated
  USING (
    bucket_id = 'exercise-media'
    AND owner_id = (SELECT auth.uid())::text
    AND (SELECT auth.uid()) IN (SELECT user_id FROM public.trainers)
  )
  WITH CHECK (
    bucket_id = 'exercise-media'
    AND owner_id = (SELECT auth.uid())::text
  );

DROP POLICY IF EXISTS "Users update own check_in photos" ON storage.objects;
CREATE POLICY "Users update own check_in photos" ON storage.objects
  FOR UPDATE TO authenticated
  USING (
    bucket_id = 'exercise-media'
    AND (storage.foldername(name))[1] = 'check_ins'
    AND owner_id = (SELECT auth.uid())::text
  )
  WITH CHECK (
    bucket_id = 'exercise-media'
    AND (storage.foldername(name))[1] = 'check_ins'
    AND owner_id = (SELECT auth.uid())::text
  );

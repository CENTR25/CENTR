-- Marketing analytics: one-time `first_student` event per trainer.
-- The app claims this flag with an atomic guarded update
-- (analytics_first_student_at IS NULL) when it first sees a student on the
-- trainer's list, so the event fires once per trainer across devices.
-- RLS: the existing trainers_update policy (own row) already covers it.
alter table public.trainers
  add column if not exists analytics_first_student_at timestamptz;

-- Backfill: trainers who already have students must NOT fire the event.
update public.trainers t
set analytics_first_student_at = now()
where analytics_first_student_at is null
  and exists (select 1 from public.athletes a where a.trainer_id = t.id);

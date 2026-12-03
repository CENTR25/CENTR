-- Merge the 11 global exercises that exist twice since the 2026-11-21 bank
-- import: the old seed row was hidden (is_hidden = true) and a visible twin
-- with media was added under a NEW id. Routines built before the import kept
-- the hidden id, newer routines use the visible one, so an exercise's weight
-- history (workout_sessions.set_logs / reps_logs, keyed by exercise_id) was
-- split in two and the "anterior" hint came up empty on new days.
--
-- Repoints everything from the hidden old id to the visible new id:
--   routine_exercises.exercise_id, set_logs/reps_logs keys, trainer media.
-- Pairs = same lower(trim(name)), both global, old.created_at < new.created_at
-- (verified 2026-12-03: 11 pairs, all old hidden / new visible, no session
-- carrying both keys). Old rows stay (hidden, unreferenced) for traceability.
begin;

create temp table _ex_merge on commit drop as
select o.id as old_id, n.id as new_id
from public.exercises o
join public.exercises n
  on lower(trim(o.name)) = lower(trim(n.name)) and o.id <> n.id
where o.created_by_trainer is null and n.created_by_trainer is null
  and o.is_hidden and not n.is_hidden
  and o.created_at < n.created_at;

update public.routine_exercises re
set exercise_id = m.new_id
from _ex_merge m
where re.exercise_id = m.old_id;

-- Rename the jsonb keys old_id -> new_id (only where new_id isn't present).
do $$
declare r record;
begin
  for r in select old_id::text o, new_id::text n from _ex_merge loop
    update public.workout_sessions
    set set_logs = (set_logs - r.o) || jsonb_build_object(r.n, set_logs -> r.o)
    where set_logs ? r.o and not set_logs ? r.n;
    update public.workout_sessions
    set reps_logs = (reps_logs - r.o) || jsonb_build_object(r.n, reps_logs -> r.o)
    where reps_logs ? r.o and not reps_logs ? r.n;
  end loop;
end $$;

-- Trainer media overlays: move unless the trainer already has one on new_id.
update public.trainer_exercise_media t
set exercise_id = m.new_id
from _ex_merge m
where t.exercise_id = m.old_id
  and not exists (
    select 1 from public.trainer_exercise_media x
    where x.trainer_id = t.trainer_id and x.exercise_id = m.new_id
  );

commit;

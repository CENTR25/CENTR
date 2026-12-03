-- Routine planning blocks ("planificaciones"): a routine assigned to a student
-- for a fixed period (week / month / quarter / N weeks), tracked week by week
-- and reviewed by the trainer at the end.
--
-- * routines.default_duration_weeks: optional default length set when the
--   routine is created; prefilled (and editable) when assigning it.
-- * athlete_routines already has start_date/end_date. Each assignment row is
--   one block; the app now inserts a NEW row per assignment so past blocks are
--   kept as history. end_date NULL = open-ended (old behaviour).
-- * review_note / reviewed_at: the trainer's end-of-block review.
--   (review_note later moved to trainer-only planning_reviews:
--    add_planning_reviews_private.sql.)
-- * end_notified_at: set once the "planificación finalizada" notification was
--   sent, so the daily job notifies exactly once.
-- At the end date the routine stays active (student keeps training); the block
-- shows "pendiente de revisión" until reviewed.
-- RLS: covered by the existing athlete_routines / routines policies
-- (trainer of the athlete may update; student may only read their own).

alter table public.routines
  add column if not exists default_duration_weeks integer
    check (default_duration_weeks is null
           or default_duration_weeks between 1 and 104);

alter table public.athlete_routines
  add column if not exists review_note text,
  add column if not exists reviewed_at timestamptz,
  add column if not exists end_notified_at timestamptz;

-- Daily: notify the trainer once when an active block's end date has passed
-- (Argentina calendar day, the app's users' timezone).
create or replace function public.notify_finished_plannings()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_today date := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
begin
  for r in
    select ar.id, ar.athlete_id, t.user_id as trainer_user,
           coalesce(a.name, 'Alumno') as athlete_name,
           coalesce(ro.title, 'Rutina') as routine_title,
           coalesce(a.user_id, a.id) as student_uid
    from public.athlete_routines ar
    join public.athletes a on a.id = ar.athlete_id
    join public.trainers t on t.id = a.trainer_id
    left join public.routines ro on ro.id = ar.routine_id
    where ar.is_active
      and ar.end_date is not null
      and ar.end_date < v_today
      and ar.end_notified_at is null
      and ar.reviewed_at is null
  loop
    insert into public.notifications (user_id, type, title, message, data, is_read)
    values (
      r.trainer_user,
      'planningFinished',
      'Planificación finalizada',
      r.athlete_name || ' terminó la planificación de "' || r.routine_title
        || '". Revisala y armá la siguiente.',
      jsonb_build_object('athlete_id', r.athlete_id, 'student_id', r.student_uid,
                         'athlete_routine_id', r.id),
      false
    );
    update public.athlete_routines set end_notified_at = now() where id = r.id;
  end loop;
end;
$$;

revoke all on function public.notify_finished_plannings() from public, anon, authenticated;

select cron.unschedule('notify-finished-plannings')
where exists (select 1 from cron.job where jobname = 'notify-finished-plannings');

-- 11:00 UTC = 08:00 Argentina.
select cron.schedule('notify-finished-plannings', '0 11 * * *',
  $$ select public.notify_finished_plannings(); $$);

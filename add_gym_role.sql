-- Gym role ("Gimnasio"): a gym owns its "profes de sala" (trainers with
-- trainers.gym_id set) and, through them, their students. Decisions
-- (2026-12-04, see brain/decisions.md "Gym role"):
--   * a trainer belongs to at most one gym;
--   * the gym has READ-ONLY oversight (students, sessions, check-ins,
--     routines, the profes' private exercises). Its only writes are the two
--     SECURITY DEFINER RPCs below (reassign a student, remove a profe);
--   * the gym pays: profes de sala skip the per-trainer subscription cap and
--     share the gym's cap gyms.max_students (null = unlimited), set by admin;
--   * gym + profe accounts are provisioned server-side by the admin-auth
--     Edge Function (service role), never by client inserts.
-- Every gym read is a SEPARATE permissive SELECT policy (*_gym_read), so the
-- existing trainer/student/admin policies are untouched.

-- 1. Role ------------------------------------------------------------------
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('admin', 'trainer', 'student', 'gym'));

-- 2. Gyms + link ------------------------------------------------------------
create table if not exists public.gyms (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  name text not null,
  logo_url text,
  phone text,
  max_students integer check (max_students is null or max_students >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.trainers
  add column if not exists gym_id uuid references public.gyms(id) on delete set null;
create index if not exists trainers_gym_id_idx on public.trainers (gym_id)
  where gym_id is not null;

-- 3. Helpers ----------------------------------------------------------------
create or replace function private.my_gym_id()
returns uuid language sql stable security definer set search_path = ''
as $$ select id from public.gyms where user_id = (select auth.uid()); $$;

-- Athlete whose trainer is a profe of MY gym.
create or replace function private.gym_trains_athlete(p_athlete_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.athletes a
    join public.trainers t on t.id = a.trainer_id
    where a.id = p_athlete_id
      and t.gym_id is not null
      and t.gym_id = (select private.my_gym_id())
  );
$$;

create or replace function private.gym_has_trainer(p_trainer_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.trainers t
    where t.id = p_trainer_id
      and t.gym_id is not null
      and t.gym_id = (select private.my_gym_id())
  );
$$;

revoke all on function private.my_gym_id() from public, anon;
revoke all on function private.gym_trains_athlete(uuid) from public, anon;
revoke all on function private.gym_has_trainer(uuid) from public, anon;
grant execute on function private.my_gym_id() to authenticated;
grant execute on function private.gym_trains_athlete(uuid) to authenticated;
grant execute on function private.gym_has_trainer(uuid) to authenticated;

-- 4. gyms RLS + column guards ----------------------------------------------
alter table public.gyms enable row level security;

drop policy if exists gyms_select on public.gyms;
create policy gyms_select on public.gyms for select to authenticated
  using (
    user_id = (select auth.uid())
    or (select private.get_role()) = 'admin'
    or id = (select t.gym_id from public.trainers t
             where t.user_id = (select auth.uid()))
  );

drop policy if exists gyms_update_own on public.gyms;
create policy gyms_update_own on public.gyms for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists gyms_admin_all on public.gyms;
create policy gyms_admin_all on public.gyms for all to authenticated
  using ((select private.get_role()) = 'admin')
  with check ((select private.get_role()) = 'admin');

revoke all on public.gyms from anon;

-- A gym edits its name/logo/phone only; the cap and owner are admin-only.
create or replace function private.guard_gym_columns()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if (select private.get_role()) = 'gym' and (
       new.max_students is distinct from old.max_students
    or new.user_id      is distinct from old.user_id
  ) then
    raise exception 'gyms cannot change their own student cap or owner';
  end if;
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists gyms_guard_columns on public.gyms;
create trigger gyms_guard_columns before update on public.gyms
  for each row execute function private.guard_gym_columns();

-- trainers_update lets a trainer edit its own row: never its gym link
-- (joining a gym would expose its students and swap its billing cap).
create or replace function private.guard_trainer_gym_id()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.gym_id is distinct from old.gym_id
     and coalesce((select private.get_role()), '') = 'trainer' then
    raise exception 'trainers cannot change their gym';
  end if;
  return new;
end;
$$;
drop trigger if exists trainers_guard_gym_id on public.trainers;
create trigger trainers_guard_gym_id before update on public.trainers
  for each row execute function private.guard_trainer_gym_id();

-- 5. Read-only gym policies -------------------------------------------------
drop policy if exists athletes_gym_read on public.athletes;
create policy athletes_gym_read on public.athletes for select to authenticated
  using ((select private.gym_trains_athlete(id)));

drop policy if exists routines_gym_read on public.routines;
create policy routines_gym_read on public.routines for select to authenticated
  using ((select private.gym_has_trainer(trainer_id)));

drop policy if exists routine_exercises_gym_read on public.routine_exercises;
create policy routine_exercises_gym_read on public.routine_exercises
  for select to authenticated
  using (exists (select 1 from public.routines r
                 where r.id = routine_exercises.routine_id
                   and (select private.gym_has_trainer(r.trainer_id))));

drop policy if exists routine_day_titles_gym_read on public.routine_day_titles;
create policy routine_day_titles_gym_read on public.routine_day_titles
  for select to authenticated
  using (exists (select 1 from public.routines r
                 where r.id = routine_day_titles.routine_id
                   and (select private.gym_has_trainer(r.trainer_id))));

drop policy if exists athlete_routines_gym_read on public.athlete_routines;
create policy athlete_routines_gym_read on public.athlete_routines
  for select to authenticated
  using ((select private.gym_trains_athlete(athlete_id)));

drop policy if exists planning_reviews_gym_read on public.planning_reviews;
create policy planning_reviews_gym_read on public.planning_reviews
  for select to authenticated
  using (exists (select 1 from public.athlete_routines ar
                 where ar.id = planning_reviews.athlete_routine_id
                   and (select private.gym_trains_athlete(ar.athlete_id))));

drop policy if exists exercises_gym_read on public.exercises;
create policy exercises_gym_read on public.exercises for select to authenticated
  using (created_by_trainer is not null
         and (select private.gym_has_trainer(created_by_trainer)));

drop policy if exists trainer_exercise_media_gym_read on public.trainer_exercise_media;
create policy trainer_exercise_media_gym_read on public.trainer_exercise_media
  for select to authenticated
  using ((select private.gym_has_trainer(trainer_id)));

drop policy if exists workout_sessions_gym_read on public.workout_sessions;
create policy workout_sessions_gym_read on public.workout_sessions
  for select to authenticated
  using ((select private.gym_trains_athlete(athlete_id)));

drop policy if exists check_ins_gym_read on public.check_ins;
create policy check_ins_gym_read on public.check_ins for select to authenticated
  using (exists (select 1 from public.athletes a
                 where a.user_id = check_ins.user_id
                   and (select private.gym_trains_athlete(a.id))));

drop policy if exists streaks_gym_read on public.streaks;
create policy streaks_gym_read on public.streaks for select to authenticated
  using ((select private.gym_trains_athlete(athlete_id)));

drop policy if exists daily_steps_gym_read on public.daily_steps;
create policy daily_steps_gym_read on public.daily_steps for select to authenticated
  using ((select private.gym_trains_athlete(athlete_id)));

drop policy if exists body_progress_gym_read on public.body_progress;
create policy body_progress_gym_read on public.body_progress for select to authenticated
  using ((select private.gym_trains_athlete(athlete_id)));

drop policy if exists athlete_intake_gym_read on public.athlete_intake;
create policy athlete_intake_gym_read on public.athlete_intake for select to authenticated
  using ((select private.gym_trains_athlete(athlete_id)));

-- 6. Gym write RPCs (the gym's only writes) ---------------------------------
create or replace function public.gym_reassign_student(p_athlete_id uuid, p_trainer_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_gym uuid := (select private.my_gym_id());
begin
  if v_gym is null then raise exception 'No autorizado'; end if;
  if not (select private.gym_trains_athlete(p_athlete_id)) then
    raise exception 'El alumno no pertenece a tu gimnasio';
  end if;
  if not (select private.gym_has_trainer(p_trainer_id)) then
    raise exception 'El profe no pertenece a tu gimnasio';
  end if;
  update public.athletes set trainer_id = p_trainer_id, updated_at = now()
   where id = p_athlete_id
     and trainer_id in (select t.id from public.trainers t where t.gym_id = v_gym);
end;
$$;

-- Unlink a profe with no students and deactivate the account.
create or replace function public.gym_remove_trainer(p_trainer_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_gym uuid := (select private.my_gym_id()); v_user uuid;
begin
  if v_gym is null then raise exception 'No autorizado'; end if;
  select user_id into v_user from public.trainers
   where id = p_trainer_id and gym_id = v_gym;
  if v_user is null then raise exception 'El profe no pertenece a tu gimnasio'; end if;
  if exists (select 1 from public.athletes where trainer_id = p_trainer_id) then
    raise exception 'Reasigná sus alumnos antes de quitar al profe';
  end if;
  update public.trainers set gym_id = null where id = p_trainer_id and gym_id = v_gym;
  update public.profiles set is_active = false where id = v_user;
end;
$$;

revoke all on function public.gym_reassign_student(uuid, uuid) from public, anon;
revoke all on function public.gym_remove_trainer(uuid) from public, anon;
grant execute on function public.gym_reassign_student(uuid, uuid) to authenticated;
grant execute on function public.gym_remove_trainer(uuid) to authenticated;

-- 7. Billing: gym profes share the gym's cap --------------------------------
create or replace function private.billing_student_cap(p_trainer_id uuid)
returns integer language plpgsql stable security definer set search_path = ''
as $$
declare
  v_default constant integer := 10;
  v_found boolean := false;
  v_cap integer;
  v_unlimited boolean := false;
  v_gym uuid;
  r record;
begin
  -- Profe de sala: the gym's cap (null = unlimited), counted gym-wide by
  -- private.enforce_max_students. Trainer subscriptions don't apply.
  select gym_id into v_gym from public.trainers where id = p_trainer_id;
  if v_gym is not null then
    return (select g.max_students from public.gyms g where g.id = v_gym);
  end if;

  for r in
    select p.max_students
      from public.trainer_subscriptions s
      join public.subscription_plans p on p.id = s.plan_id
     where s.trainer_id = p_trainer_id
       and s.is_active
       and s.status <> 'pending'
       and now() < greatest(
             s.ends_at + case when s.source = 'mp' and s.status = 'authorized'
                              then interval '24 hours' else interval '0' end,
             coalesce(s.grace_until, s.ends_at))
  loop
    v_found := true;
    if r.max_students is null then
      v_unlimited := true;
    else
      v_cap := greatest(coalesce(v_cap, 0), r.max_students);
    end if;
  end loop;

  if not v_found then return v_default; end if;
  if v_unlimited then return null; end if;
  return v_cap;
end;
$$;

create or replace function private.enforce_max_students()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_cap integer;
  v_count integer;
  v_gym uuid;
begin
  if new.trainer_id is null then return new; end if;
  if tg_op = 'UPDATE' and new.trainer_id is not distinct from old.trainer_id then
    return new;
  end if;

  select gym_id into v_gym from public.trainers where id = new.trainer_id;

  if v_gym is not null then
    -- Moving a student between profes of the same gym never changes the count.
    if tg_op = 'UPDATE' and old.trainer_id is not null and exists (
         select 1 from public.trainers t where t.id = old.trainer_id and t.gym_id = v_gym) then
      return new;
    end if;
    perform pg_advisory_xact_lock(hashtextextended(v_gym::text, 0));
    select g.max_students into v_cap from public.gyms g where g.id = v_gym;
    if v_cap is null then return new; end if;
    select count(*) into v_count
      from public.athletes a join public.trainers t on t.id = a.trainer_id
     where t.gym_id = v_gym;
    if v_count >= v_cap then
      raise exception 'El gimnasio alcanzó su límite de % alumnos.', v_cap
        using errcode = 'check_violation',
              detail = 'student_limit_reached',
              hint = 'gym_cap';
    end if;
    return new;
  end if;

  perform pg_advisory_xact_lock(hashtextextended(new.trainer_id::text, 0));
  v_cap := private.billing_student_cap(new.trainer_id);
  if v_cap is null then return new; end if;
  select count(*) into v_count from public.athletes a where a.trainer_id = new.trainer_id;
  if v_count >= v_cap then
    raise exception 'Alcanzaste el limite de % alumnos de tu plan. Mejora tu plan para agregar mas alumnos.', v_cap
      using errcode = 'check_violation',
            detail = 'student_limit_reached',
            hint = 'upgrade_plan';
  end if;
  return new;
end;
$$;

-- 8. Dashboard metrics ------------------------------------------------------
-- Activity of the caller gym's students, local time Argentina. Returns null
-- for any caller that is not a gym.
create or replace function public.gym_dashboard_metrics(p_days integer default 30)
returns json language plpgsql stable security definer set search_path = ''
as $$
declare
  v_gym uuid := (select private.my_gym_id());
  v_tz constant text := 'America/Argentina/Buenos_Aires';
  v_days integer := least(greatest(coalesce(p_days, 30), 7), 90);
  v_today date := (now() at time zone v_tz)::date;
  v_result json;
begin
  if v_gym is null then return null; end if;

  with st as (                      -- the gym's students
    select a.id, a.name, a.created_at, a.user_id, t.id as trainer_id, t.name as trainer_name
      from public.athletes a join public.trainers t on t.id = a.trainer_id
     where t.gym_id = v_gym
  ),
  ses as (                          -- completed sessions, local date/hour
    select ws.athlete_id,
           (ws.started_at at time zone v_tz) as local_ts
      from public.workout_sessions ws
     where ws.is_completed
       and ws.athlete_id in (select id from st)
       and ws.started_at >= (v_today - 90)::timestamp at time zone v_tz
  ),
  win as (select * from ses where local_ts::date > v_today - v_days),
  last_ses as (select athlete_id, max(local_ts) as last_ts from ses group by athlete_id)
  select json_build_object(
    'gym_name', (select name from public.gyms where id = v_gym),
    'max_students', (select max_students from public.gyms where id = v_gym),
    'days', v_days,
    'profes', (select count(*) from public.trainers where gym_id = v_gym),
    'students', (select count(*) from st),
    'active_today', (select count(distinct athlete_id) from ses where local_ts::date = v_today),
    'active_7d', (select count(distinct athlete_id) from ses where local_ts::date > v_today - 7),
    'active_30d', (select count(distinct athlete_id) from ses where local_ts::date > v_today - 30),
    'sessions_today', (select count(*) from ses where local_ts::date = v_today),
    'sessions_7d', (select count(*) from ses where local_ts::date > v_today - 7),
    'sessions_period', (select count(*) from win),
    'new_students_30d', (select count(*) from st where created_at >= now() - interval '30 days'),
    'checkins_30d', (select count(*) from public.check_ins c
                      where c.user_id in (select user_id from st where user_id is not null)
                        and c.created_at >= now() - interval '30 days'),
    'per_day', (select coalesce(json_agg(json_build_object('d', d::date, 'n', coalesce(x.n, 0)) order by d), '[]'::json)
                  from generate_series((v_today - (v_days - 1))::timestamp, v_today::timestamp, interval '1 day') d
                  left join (select local_ts::date as day, count(*) n from win group by 1) x on x.day = d::date),
    'by_hour', (select coalesce(json_agg(json_build_object('h', h, 'n', coalesce(x.n, 0)) order by h), '[]'::json)
                  from generate_series(0, 23) h
                  left join (select extract(hour from local_ts)::int as hr, count(*) n from win group by 1) x on x.hr = h),
    'by_weekday', (select coalesce(json_agg(json_build_object('w', w, 'n', coalesce(x.n, 0)) order by w), '[]'::json)
                  from generate_series(1, 7) w
                  left join (select extract(isodow from local_ts)::int as dw, count(*) n from win group by 1) x on x.dw = w),
    'per_trainer', (select coalesce(json_agg(r order by r.sessions_7d desc, r.name), '[]'::json) from (
                  select t.id as trainer_id, t.name,
                         (select count(*) from st where st.trainer_id = t.id) as students,
                         (select count(distinct s.athlete_id) from ses s join st on st.id = s.athlete_id
                           where st.trainer_id = t.id and s.local_ts::date > v_today - 7) as active_7d,
                         (select count(*) from ses s join st on st.id = s.athlete_id
                           where st.trainer_id = t.id and s.local_ts::date > v_today - 7) as sessions_7d
                    from public.trainers t where t.gym_id = v_gym) r),
    'inactive', (select coalesce(json_agg(r order by r.last_session nulls first), '[]'::json) from (
                  select st.id as athlete_id, st.name, st.trainer_name,
                         ls.last_ts as last_session
                    from st left join last_ses ls on ls.athlete_id = st.id
                   where ls.last_ts is null or ls.last_ts::date <= v_today - 14
                   order by ls.last_ts nulls first
                   limit 20) r)
  ) into v_result;
  return v_result;
end;
$$;

revoke all on function public.gym_dashboard_metrics(integer) from public, anon;
grant execute on function public.gym_dashboard_metrics(integer) to authenticated;

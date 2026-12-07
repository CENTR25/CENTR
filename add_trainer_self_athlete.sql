-- Trainer "Mi entrenamiento": each trainer gets ONE "self athlete" row in
-- public.athletes (user_id = the trainer's auth user, trainer_id = the
-- trainer's own trainers.id) flagged is_self = true, so the trainer can use the
-- student-side app (routines, workouts, check-ins, weight, supplements, meals)
-- on themself.
--
-- RLS audit (live DB, 2026-12-07): every student-own policy is keyed on
-- private.my_athlete_id() / auth.uid() (role-agnostic) and the trainer
-- policies on trains_athlete()/trainer_id = my_trainer_id(), so the self row
-- works with NO policy changes. No policy gates on get_role() = 'student'.
-- What DOES need changing is everything that counts/lists/notifies "students":
--   * private.enforce_max_students  (plan / gym cap must not count the self row,
--     and creating the self row must never be blocked by the cap)
--   * public.notify_trainer_workout_completed (don't notify trainer about self)
--   * public.notify_finished_plannings        (same)
--   * private.gym_trains_athlete    (gym staff must not read a profe's PERSONAL
--     workouts/check-ins/weights through the gym_read policies)
--   * public.gym_dashboard_metrics, public.admin_dashboard_metrics,
--     public.gym_remove_trainer, views trainer_stats + athlete_rankings
-- Idempotent: safe to re-run.

-- 1. Column + one self row per trainer ---------------------------------------
alter table public.athletes
  add column if not exists is_self boolean not null default false;

create unique index if not exists athletes_one_self_per_trainer
  on public.athletes (trainer_id)
  where is_self;

-- 2. Guard: is_self may only be set on the trainer's OWN athlete row ----------
-- athletes_update/insert policies let a trainer write their students, so
-- without this a trainer could flag a real student as is_self to hide them from
-- the plan's student cap (or a student could flag themself).
create or replace function private.guard_athlete_is_self()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.is_self then
    if not exists (
      select 1 from public.trainers t
       where t.id = new.trainer_id and t.user_id = new.user_id
    ) then
      raise exception 'is_self is only valid on a trainer''s own athlete row';
    end if;
  end if;
  if tg_op = 'UPDATE' and old.is_self is distinct from new.is_self then
    raise exception 'athletes.is_self is immutable';
  end if;
  if tg_op = 'UPDATE' and old.is_self and new.trainer_id is distinct from old.trainer_id then
    raise exception 'the self athlete row cannot change trainer';
  end if;
  return new;
end;
$$;

drop trigger if exists athletes_guard_is_self on public.athletes;
create trigger athletes_guard_is_self
  before insert or update on public.athletes
  for each row execute function private.guard_athlete_is_self();

-- 3. RPC: lazily create the caller's self row ----------------------------------
create or replace function public.ensure_my_self_athlete()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_trainer public.trainers%rowtype;
  v_id uuid;
  v_name text;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select * into v_trainer from public.trainers where user_id = v_uid limit 1;
  if not found then
    raise exception 'only trainers have a self athlete' using errcode = '42501';
  end if;

  select id into v_id from public.athletes where user_id = v_uid;
  if v_id is not null then
    -- athletes.user_id is unique: if a row exists it must be the self row.
    if not exists (select 1 from public.athletes where id = v_id and is_self) then
      raise exception 'this account already has a student row' using errcode = '23505';
    end if;
    return v_id;
  end if;

  select coalesce(nullif(trim(v_trainer.name), ''),
                  nullif(trim((select p.email from public.profiles p where p.id = v_uid)), ''),
                  'Entrenador')
    into v_name;

  insert into public.athletes (user_id, trainer_id, name, is_self)
  values (v_uid, v_trainer.id, v_name, true)
  on conflict (user_id) do nothing
  returning id into v_id;

  if v_id is null then
    select id into v_id from public.athletes where user_id = v_uid and is_self;
  end if;
  return v_id;
end;
$$;

revoke all on function public.ensure_my_self_athlete() from public, anon;
grant execute on function public.ensure_my_self_athlete() to authenticated;

-- 4. Student cap: self row neither counts nor is blocked ------------------------
create or replace function private.enforce_max_students()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cap integer;
  v_count integer;
  v_gym uuid;
begin
  if new.trainer_id is null then return new; end if;
  -- The trainer's own self row is not a student.
  if new.is_self then return new; end if;
  if tg_op = 'UPDATE' and new.trainer_id is not distinct from old.trainer_id then
    return new;
  end if;

  select gym_id into v_gym from public.trainers where id = new.trainer_id;

  if v_gym is not null then
    if tg_op = 'UPDATE' and old.trainer_id is not null and exists (
         select 1 from public.trainers t where t.id = old.trainer_id and t.gym_id = v_gym) then
      return new;
    end if;
    perform pg_advisory_xact_lock(hashtextextended(v_gym::text, 0));
    select g.max_students into v_cap from public.gyms g where g.id = v_gym;
    if v_cap is null then return new; end if;
    select count(*) into v_count
      from public.athletes a join public.trainers t on t.id = a.trainer_id
     where t.gym_id = v_gym and not a.is_self;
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
  select count(*) into v_count
    from public.athletes a where a.trainer_id = new.trainer_id and not a.is_self;
  if v_count >= v_cap then
    raise exception 'Alcanzaste el limite de % alumnos de tu plan. Mejora tu plan para agregar mas alumnos.', v_cap
      using errcode = 'check_violation',
            detail = 'student_limit_reached',
            hint = 'upgrade_plan';
  end if;
  return new;
end;
$$;

-- 5. Notifications: never notify a trainer about their own activity -------------
create or replace function public.notify_trainer_workout_completed()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_trainer_user uuid; v_name text; v_user uuid; v_minutes int;
begin
  if new.is_completed is not true then return new; end if;
  select t.user_id, coalesce(a.name, 'Alumno'), coalesce(a.user_id, a.id)
    into v_trainer_user, v_name, v_user
  from public.athletes a join public.trainers t on t.id = a.trainer_id
  where a.id = new.athlete_id and not a.is_self;
  if v_trainer_user is null then return new; end if;
  v_minutes := round(coalesce(new.duration_seconds, 0) / 60.0);
  insert into public.notifications (user_id, type, title, message, data, is_read)
  values (v_trainer_user,'workoutCompleted','¡Entrenamiento completado!',
    v_name || ' completó su entrenamiento' || case when v_minutes > 0 then ' en ' || v_minutes || ' min' else '' end,
    jsonb_build_object('student_id', v_user, 'athlete_id', new.athlete_id), false);
  return new;
exception when others then return new;
end; $$;

create or replace function public.notify_finished_plannings()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare r record; v_today date := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
begin
  for r in
    select ar.id, ar.athlete_id, t.user_id as trainer_user,
           coalesce(a.name, 'Alumno') as athlete_name,
           coalesce(ro.title, 'Rutina') as routine_title,
           coalesce(a.user_id, a.id) as student_uid
    from public.athlete_routines ar
    join public.athletes a on a.id = ar.athlete_id and not a.is_self
    join public.trainers t on t.id = a.trainer_id
    left join public.routines ro on ro.id = ar.routine_id
    where ar.is_active and ar.end_date is not null and ar.end_date < v_today
      and ar.end_notified_at is null and ar.reviewed_at is null
  loop
    insert into public.notifications (user_id, type, title, message, data, is_read)
    values (
      r.trainer_user, 'planningFinished', 'Planificación finalizada',
      r.athlete_name || ' terminó la planificación de "' || r.routine_title || '". Revisala y armá la siguiente.',
      jsonb_build_object('athlete_id', r.athlete_id, 'student_id', r.student_uid, 'athlete_routine_id', r.id),
      false
    );
    update public.athlete_routines set end_notified_at = now() where id = r.id;
  end loop;
end; $$;

-- 6. Gym: a profe's personal data is not the gym's student data ------------------
create or replace function private.gym_trains_athlete(p_athlete_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.athletes a
    join public.trainers t on t.id = a.trainer_id
    where a.id = p_athlete_id
      and not a.is_self
      and t.gym_id is not null
      and t.gym_id = (select private.my_gym_id())
  );
$$;

create or replace function public.gym_dashboard_metrics(p_days integer default 30)
returns json
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_gym uuid := (select private.my_gym_id());
  v_tz constant text := 'America/Argentina/Buenos_Aires';
  v_days integer := least(greatest(coalesce(p_days, 30), 7), 90);
  v_today date := (now() at time zone v_tz)::date;
  v_result json;
begin
  if v_gym is null then return null; end if;

  with st as (
    select a.id, a.name, a.created_at, a.user_id, t.id as trainer_id, t.name as trainer_name
    from public.athletes a
    join public.trainers t on t.id = a.trainer_id
    where t.gym_id = v_gym and not a.is_self
  ),
  ses as (
    select ws.athlete_id, (ws.started_at at time zone v_tz) as local_ts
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
        select st.id as athlete_id, st.name, st.trainer_name, ls.last_ts as last_session
        from st left join last_ses ls on ls.athlete_id = st.id
        where ls.last_ts is null or ls.last_ts::date <= v_today - 14
        order by ls.last_ts nulls first limit 20) r)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.gym_remove_trainer(p_trainer_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid := (select private.my_gym_id());
  v_user uuid;
begin
  if v_gym is null then raise exception 'No autorizado'; end if;
  select user_id into v_user from public.trainers where id = p_trainer_id and gym_id = v_gym;
  if v_user is null then raise exception 'El profe no pertenece a tu gimnasio'; end if;
  if exists (select 1 from public.athletes where trainer_id = p_trainer_id and not is_self) then
    raise exception 'Reasigná sus alumnos antes de quitar al profe';
  end if;
  update public.trainers set gym_id = null where id = p_trainer_id and gym_id = v_gym;
  update public.profiles set is_active = false where id = v_user;
end;
$$;

-- 7. Admin counts ------------------------------------------------------------------
create or replace function public.admin_dashboard_metrics()
returns json
language sql
security definer
set search_path = 'public'
as $$
  SELECT CASE WHEN (SELECT private.get_role()) <> 'admin' THEN
    json_build_object('ingresos_mes', 0, 'suscripciones_activas', 0, 'total_trainers', 0, 'total_alumnos', 0)
  ELSE
    json_build_object(
      'ingresos_mes', COALESCE((
        SELECT SUM(p.price) FROM trainer_subscriptions ts
        JOIN subscription_plans p ON p.id = ts.plan_id
        WHERE ts.is_active AND ts.ends_at > now()
      ), 0),
      'suscripciones_activas', (
        SELECT count(*) FROM trainer_subscriptions WHERE is_active AND ends_at > now()
      ),
      'total_trainers', (SELECT count(*) FROM trainers),
      'total_alumnos', (SELECT count(*) FROM athletes WHERE NOT is_self)
    )
  END;
$$;

-- 8. Views (keep security_invoker) -----------------------------------------------------
create or replace view public.trainer_stats with (security_invoker = true) as
 SELECT t.id AS trainer_id,
    t.name,
    count(DISTINCT a.id) AS total_athletes,
    ( SELECT subscriptions.max_students
           FROM subscriptions
          WHERE subscriptions.trainer_id = t.id AND subscriptions.status = 'active'::text
         LIMIT 1) AS max_athletes,
    count(DISTINCT r.id) AS total_routines,
    count(DISTINCT mp.id) AS total_meal_plans
   FROM trainers t
     LEFT JOIN athletes a ON a.trainer_id = t.id AND NOT a.is_self
     LEFT JOIN routines r ON r.trainer_id = t.id
     LEFT JOIN meal_plans mp ON mp.trainer_id = t.id
  GROUP BY t.id, t.name;

create or replace view public.athlete_rankings with (security_invoker = true) as
 SELECT a.id AS athlete_id,
    a.name,
    a.trainer_id,
    COALESCE(s.current_count, 0) AS current_streak,
    COALESCE(ds.total_steps, 0::bigint) AS weekly_steps,
    COALESCE(wl.workouts_this_week, 0::bigint) AS workouts_this_week
   FROM athletes a
     LEFT JOIN streaks s ON s.athlete_id = a.id AND s.type = 'workout'::text
     LEFT JOIN ( SELECT daily_steps.athlete_id, sum(daily_steps.step_count) AS total_steps
           FROM daily_steps
          WHERE daily_steps.date >= date_trunc('week'::text, CURRENT_DATE::timestamp with time zone)
          GROUP BY daily_steps.athlete_id) ds ON ds.athlete_id = a.id
     LEFT JOIN ( SELECT workout_logs.athlete_id, count(DISTINCT workout_logs.date) AS workouts_this_week
           FROM workout_logs
          WHERE workout_logs.date >= date_trunc('week'::text, CURRENT_DATE::timestamp with time zone)
          GROUP BY workout_logs.athlete_id) wl ON wl.athlete_id = a.id
  WHERE NOT a.is_self;

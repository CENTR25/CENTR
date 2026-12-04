-- Scheduled planning blocks (Alan request 2026-12-04: "weeks 1-4 at 10-12
-- reps, weeks 5-8 at 6-8 reps"). The trainer chains phases by assigning the
-- next routine with a FUTURE start_date: the app inserts it as an active
-- athlete_routines row without deactivating the current block.
--
-- Meaning of is_active from now on: "current OR scheduled". The current block
-- is the newest active row whose start_date has passed (the student app
-- already picks it that way, so the switch happens on the start date itself).
--
-- This daily job keeps the data tidy: once a scheduled block has started, the
-- older active blocks of that athlete are deactivated (they become history).
-- No schema change; RLS unchanged.

create or replace function public.activate_scheduled_plannings()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_today date := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
begin
  update public.athlete_routines ar
     set is_active = false
    from (
      select athlete_id, max(start_date) as current_start
        from public.athlete_routines
       where is_active and start_date <= v_today
       group by athlete_id
    ) cur
   where ar.athlete_id = cur.athlete_id
     and ar.is_active
     and ar.start_date < cur.current_start;
end;
$$;

revoke all on function public.activate_scheduled_plannings() from public, anon, authenticated;

select cron.unschedule('activate-scheduled-plannings')
where exists (select 1 from cron.job where jobname = 'activate-scheduled-plannings');

-- 03:05 UTC = 00:05 Argentina.
select cron.schedule('activate-scheduled-plannings', '5 3 * * *',
  $$ select public.activate_scheduled_plannings(); $$);

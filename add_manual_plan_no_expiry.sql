-- Manual (admin-assigned) trainer plans can be open-ended.
--
-- admin_change_trainer_plan used to always set ends_at = start + plan
-- duration_days (30), so trainers Alan invites by hand lapsed after a month
-- (expiry banner + student cap back to the free default). New p_no_expiry flag
-- stores the same "never expires" sentinel the free plan already uses
-- (trainer-signup FREE_UNTIL = 2099-12-31T23:59:59Z).
--
-- The old 3-arg signature is dropped (not overloaded) so PostgREST can't hit
-- an ambiguous call when the client omits p_no_expiry.

drop function if exists public.admin_change_trainer_plan(uuid, uuid, timestamptz);

create or replace function public.admin_change_trainer_plan(
  p_trainer_id uuid,
  p_plan_id uuid,
  p_starts_at timestamptz default now(),
  p_no_expiry boolean default false
) returns uuid
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_days int;
  v_new_id uuid;
  v_start timestamptz := coalesce(p_starts_at, now());
  v_end timestamptz;
begin
  if (select private.get_role()) is distinct from 'admin' then
    raise exception 'No autorizado' using errcode = '42501';
  end if;

  select duration_days into v_days from public.subscription_plans where id = p_plan_id;
  if v_days is null then
    raise exception 'Plan no encontrado' using errcode = 'P0002';
  end if;

  -- Serialize concurrent changes for the same trainer.
  perform 1 from public.trainers where id = p_trainer_id for update;
  if not found then
    raise exception 'Entrenador no encontrado' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from public.trainer_subscriptions
    where trainer_id = p_trainer_id
      and source = 'mp'
      and mp_preapproval_id is not null
      and status in ('authorized', 'pending', 'paused', 'past_due')
  ) then
    raise exception 'mp_subscription_active' using errcode = 'P0001';
  end if;

  v_end := case
    when coalesce(p_no_expiry, false) then timestamptz '2099-12-31 23:59:59+00'
    else v_start + make_interval(days => v_days)
  end;

  update public.trainer_subscriptions
     set is_active = false, updated_at = now()
   where trainer_id = p_trainer_id and is_active;

  insert into public.trainer_subscriptions (trainer_id, plan_id, starts_at, ends_at, is_active)
  values (p_trainer_id, p_plan_id, v_start, v_end, true)
  returning id into v_new_id;

  return v_new_id;
end;
$$;

revoke all on function public.admin_change_trainer_plan(uuid, uuid, timestamptz, boolean) from public, anon;
grant execute on function public.admin_change_trainer_plan(uuid, uuid, timestamptz, boolean) to authenticated;

-- One-off (2026-12-22, Alan): the trainers he invited by hand were all about
-- to lapse on 2026-12-26. Make every live manual row open-ended.
update public.trainer_subscriptions
   set ends_at = timestamptz '2099-12-31 23:59:59+00', updated_at = now()
 where source = 'manual'
   and is_active
   and ends_at > now()
   and ends_at < timestamptz '2099-12-31 23:59:59+00';

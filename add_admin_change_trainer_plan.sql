-- Admin plan change for a trainer: atomically retire the trainer's other live
-- subscription rows and insert the new one. Replaces the client-side bare
-- INSERT that left trainers on their old plan (duplicate active rows).
--
-- Safety: refuses when the trainer has a live Mercado Pago preapproval
-- (source='mp' and status authorized/pending/paused/past_due). Swapping the plan
-- row would orphan a recurring charge that this function cannot cancel (MP calls
-- live in edge functions). The admin must cancel it via MP first (mp-manage).
-- A preapproval already cancelled on MP (paid-through period) is retired normally.

create or replace function public.admin_change_trainer_plan(
  p_trainer_id uuid,
  p_plan_id uuid,
  p_starts_at timestamptz default now()
) returns uuid
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_days int;
  v_new_id uuid;
  v_start timestamptz := coalesce(p_starts_at, now());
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

  update public.trainer_subscriptions
     set is_active = false, updated_at = now()
   where trainer_id = p_trainer_id and is_active;

  insert into public.trainer_subscriptions (trainer_id, plan_id, starts_at, ends_at, is_active)
  values (p_trainer_id, p_plan_id, v_start, v_start + make_interval(days => v_days), true)
  returning id into v_new_id;

  return v_new_id;
end;
$$;

revoke all on function public.admin_change_trainer_plan(uuid, uuid, timestamptz) from public, anon;
grant execute on function public.admin_change_trainer_plan(uuid, uuid, timestamptz) to authenticated;

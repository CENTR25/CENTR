-- One-time cleanup: keep only the newest active row per trainer (by created_at)
-- and deactivate older active duplicates left behind by the old assign flow.
-- Only touches manual rows with no MP preapproval. Trainer 49a6d389-... is
-- skipped on purpose: its older Empresarial row is a grandfathered grant valid
-- until 2027-01-31, so the owner decides which row wins.
with ranked as (
  select id,
         row_number() over (partition by trainer_id order by created_at desc, starts_at desc) rn
  from public.trainer_subscriptions
  where is_active and trainer_id is not null
    and trainer_id <> '49a6d389-f7c0-415b-b12a-338a30747d88'
)
update public.trainer_subscriptions ts
   set is_active = false, updated_at = now()
  from ranked r
 where ts.id = r.id and r.rn > 1
   and ts.source = 'manual' and ts.mp_preapproval_id is null;

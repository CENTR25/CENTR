-- Opt-in sharing of menstrual cycle data with the student's own trainer.
--
-- Supersedes the "owner-only" rule of add_menstrual_cycle_tracking.sql only
-- for READS, and only when the student explicitly turns sharing on
-- (default OFF). Trainers get SELECT, never insert/update/delete. Admins get
-- nothing. Turning tracking or sharing off hides everything immediately.

alter table public.menstrual_cycle_settings
  add column if not exists share_with_trainer boolean not null default false;

-- Trainer of this student, while she has tracking AND sharing on.
drop policy if exists menstrual_cycle_settings_select_trainer on public.menstrual_cycle_settings;
create policy menstrual_cycle_settings_select_trainer on public.menstrual_cycle_settings
  for select to authenticated
  using (
    enabled
    and share_with_trainer
    and exists (
      select 1 from public.athletes a
      where a.user_id = menstrual_cycle_settings.user_id
        and a.trainer_id = (select private.my_trainer_id())
    )
  );

-- Entries follow the settings row: visible only while that row is visible to
-- the same trainer (the subquery runs under the trainer policy above).
drop policy if exists menstrual_cycle_entries_select_trainer on public.menstrual_cycle_entries;
create policy menstrual_cycle_entries_select_trainer on public.menstrual_cycle_entries
  for select to authenticated
  using (
    exists (
      select 1 from public.menstrual_cycle_settings s
      join public.athletes a on a.user_id = s.user_id
      where s.user_id = menstrual_cycle_entries.user_id
        and s.enabled
        and s.share_with_trainer
        and a.trainer_id = (select private.my_trainer_id())
    )
  );

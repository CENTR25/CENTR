-- Contraceptive method + daily symptom/mood log for the student cycle feature
-- (Alan request 2026-12-04). Applied to prod 2026-12-04.
--
-- Even more sensitive than period dates, so these live in their OWN tables with
-- owner-only RLS and deliberately NO trainer policy: the existing opt-in
-- "share with trainer" (add_menstrual_cycle_trainer_sharing.sql) keeps exposing
-- period dates only. Nothing here is visible to trainers, gyms or admins.
-- (The method is NOT a column on menstrual_cycle_settings because trainers can
-- already SELECT whole rows of that table when she shares.)

create table if not exists public.menstrual_cycle_health (
  user_id uuid primary key default auth.uid()
    references auth.users(id) on delete cascade,
  contraceptive_method text
    check (contraceptive_method in
      ('none', 'pill', 'hormonal_iud', 'copper_iud', 'patch', 'other')),
  updated_at timestamptz not null default now()
);

create table if not exists public.menstrual_cycle_daily_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid()
    references auth.users(id) on delete cascade,
  log_date date not null,
  mood text
    check (mood in ('happy', 'calm', 'energetic', 'tired', 'sensitive',
                    'sad', 'anxious', 'irritable')),
  symptoms text[] not null default '{}'
    check (symptoms <@ array['bloating', 'cramps', 'headache', 'fatigue',
      'breast_tenderness', 'back_pain', 'nausea', 'acne', 'cravings',
      'insomnia', 'emotional', 'low_libido']::text[]),
  updated_at timestamptz not null default now(),
  unique (user_id, log_date)
);

create index if not exists menstrual_cycle_daily_logs_user_date_idx
  on public.menstrual_cycle_daily_logs (user_id, log_date desc);

alter table public.menstrual_cycle_health enable row level security;
alter table public.menstrual_cycle_daily_logs enable row level security;

revoke all on public.menstrual_cycle_health from anon;
revoke all on public.menstrual_cycle_daily_logs from anon;

drop policy if exists menstrual_cycle_health_select_own on public.menstrual_cycle_health;
create policy menstrual_cycle_health_select_own on public.menstrual_cycle_health
  for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists menstrual_cycle_health_insert_own on public.menstrual_cycle_health;
create policy menstrual_cycle_health_insert_own on public.menstrual_cycle_health
  for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists menstrual_cycle_health_update_own on public.menstrual_cycle_health;
create policy menstrual_cycle_health_update_own on public.menstrual_cycle_health
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
drop policy if exists menstrual_cycle_health_delete_own on public.menstrual_cycle_health;
create policy menstrual_cycle_health_delete_own on public.menstrual_cycle_health
  for delete to authenticated using (user_id = (select auth.uid()));

drop policy if exists menstrual_cycle_daily_logs_select_own on public.menstrual_cycle_daily_logs;
create policy menstrual_cycle_daily_logs_select_own on public.menstrual_cycle_daily_logs
  for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists menstrual_cycle_daily_logs_insert_own on public.menstrual_cycle_daily_logs;
create policy menstrual_cycle_daily_logs_insert_own on public.menstrual_cycle_daily_logs
  for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists menstrual_cycle_daily_logs_update_own on public.menstrual_cycle_daily_logs;
create policy menstrual_cycle_daily_logs_update_own on public.menstrual_cycle_daily_logs
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
drop policy if exists menstrual_cycle_daily_logs_delete_own on public.menstrual_cycle_daily_logs;
create policy menstrual_cycle_daily_logs_delete_own on public.menstrual_cycle_daily_logs
  for delete to authenticated using (user_id = (select auth.uid()));

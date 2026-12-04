-- Opt-in menstrual cycle tracking for students (NOT yet applied — review first).
--
-- Sensitive health data: ONLY the owning user can read or write it. There is
-- deliberately no trainer or admin policy, no view, no SECURITY DEFINER
-- function and no trigger/notification that reads these tables. Both tables
-- live on their own (never as columns on athletes/profiles, which trainers
-- can read) so even the opt-in flag is not visible to staff.
--
-- The prediction rule (average cycle length, 5-day warning window) lives in
-- the client: lib/core/utils/menstrual_cycle.dart.

-- 1. Per-user settings: opt-in flag, typical length fallback, and when she
--    answered the one-time home prompt ("¿Querés registrar tu ciclo?") so it
--    never reappears, on any device. Banner dismissals are session-local in
--    the app and are not stored.
create table if not exists public.menstrual_cycle_settings (
  user_id uuid primary key default auth.uid()
    references auth.users(id) on delete cascade,
  enabled boolean not null default false,
  typical_cycle_length smallint
    check (typical_cycle_length between 15 and 60),
  prompt_answered_at timestamptz,
  updated_at timestamptz not null default now()
);

-- 2. History of period start dates (calendar dates, local to the user).
create table if not exists public.menstrual_cycle_entries (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid()
    references auth.users(id) on delete cascade,
  period_start date not null,
  created_at timestamptz not null default now(),
  unique (user_id, period_start)
);

create index if not exists menstrual_cycle_entries_user_start_idx
  on public.menstrual_cycle_entries (user_id, period_start desc);

alter table public.menstrual_cycle_settings enable row level security;
alter table public.menstrual_cycle_entries enable row level security;

-- Owner-only policies, one per command. WITH CHECK on insert/update stops a
-- user from writing or re-assigning a row to another user_id.
drop policy if exists menstrual_cycle_settings_select_own on public.menstrual_cycle_settings;
create policy menstrual_cycle_settings_select_own on public.menstrual_cycle_settings
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists menstrual_cycle_settings_insert_own on public.menstrual_cycle_settings;
create policy menstrual_cycle_settings_insert_own on public.menstrual_cycle_settings
  for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists menstrual_cycle_settings_update_own on public.menstrual_cycle_settings;
create policy menstrual_cycle_settings_update_own on public.menstrual_cycle_settings
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists menstrual_cycle_settings_delete_own on public.menstrual_cycle_settings;
create policy menstrual_cycle_settings_delete_own on public.menstrual_cycle_settings
  for delete to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists menstrual_cycle_entries_select_own on public.menstrual_cycle_entries;
create policy menstrual_cycle_entries_select_own on public.menstrual_cycle_entries
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists menstrual_cycle_entries_insert_own on public.menstrual_cycle_entries;
create policy menstrual_cycle_entries_insert_own on public.menstrual_cycle_entries
  for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists menstrual_cycle_entries_update_own on public.menstrual_cycle_entries;
create policy menstrual_cycle_entries_update_own on public.menstrual_cycle_entries
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists menstrual_cycle_entries_delete_own on public.menstrual_cycle_entries;
create policy menstrual_cycle_entries_delete_own on public.menstrual_cycle_entries
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- No anonymous access at all (RLS would already deny, this removes the grant).
revoke all on public.menstrual_cycle_settings from anon;
revoke all on public.menstrual_cycle_entries from anon;

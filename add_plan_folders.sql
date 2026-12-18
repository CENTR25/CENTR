-- Trainer library folders for routines and meal plans ("Carpetas").
--
-- One table, split by kind ('routine' | 'meal_plan'), owned by a trainer.
-- routines.folder_id / meal_plans.folder_id: nullable, ON DELETE SET NULL, so
-- deleting a folder only un-files its items and never deletes them.
--
-- Access model:
--   plan_folders: the owning trainer (private.my_trainer_id()) and admin can
--                 CRUD; nobody else (students, gyms) can see them.
--   routines / meal_plans folder_id: written under the existing
--                 routines_update / meal_plans_update policies (owner or
--                 admin). A trigger guarantees the folder belongs to the same
--                 trainer as the row and has the matching kind, so a trainer
--                 cannot file into another trainer's folder (or a meal-plan
--                 folder) even by guessing its id.

create table if not exists public.plan_folders (
  id uuid primary key default gen_random_uuid(),
  trainer_id uuid not null references public.trainers(id) on delete cascade,
  kind text not null check (kind in ('routine', 'meal_plan')),
  name text not null check (char_length(btrim(name)) between 1 and 60),
  created_at timestamptz not null default now()
);

create index if not exists plan_folders_trainer_kind_idx
  on public.plan_folders (trainer_id, kind);

alter table public.plan_folders enable row level security;

drop policy if exists plan_folders_select on public.plan_folders;
drop policy if exists plan_folders_insert on public.plan_folders;
drop policy if exists plan_folders_update on public.plan_folders;
drop policy if exists plan_folders_delete on public.plan_folders;

create policy plan_folders_select on public.plan_folders for select to authenticated
  using (trainer_id = (select private.my_trainer_id()) or (select private.get_role()) = 'admin');
create policy plan_folders_insert on public.plan_folders for insert to authenticated
  with check (trainer_id = (select private.my_trainer_id()) or (select private.get_role()) = 'admin');
create policy plan_folders_update on public.plan_folders for update to authenticated
  using (trainer_id = (select private.my_trainer_id()) or (select private.get_role()) = 'admin')
  with check (trainer_id = (select private.my_trainer_id()) or (select private.get_role()) = 'admin');
create policy plan_folders_delete on public.plan_folders for delete to authenticated
  using (trainer_id = (select private.my_trainer_id()) or (select private.get_role()) = 'admin');

-- Only the name is editable after creation: changing kind/trainer_id would
-- leave already-filed items pointing at a folder of the wrong kind/owner.
revoke all on public.plan_folders from anon, authenticated;
grant select, insert, delete on public.plan_folders to authenticated;
grant update (name) on public.plan_folders to authenticated;

-- ---------- folder_id on routines / meal_plans ----------
alter table public.routines
  add column if not exists folder_id uuid references public.plan_folders(id) on delete set null;
alter table public.meal_plans
  add column if not exists folder_id uuid references public.plan_folders(id) on delete set null;

create index if not exists routines_folder_id_idx on public.routines (folder_id);
create index if not exists meal_plans_folder_id_idx on public.meal_plans (folder_id);

-- Same-trainer + same-kind guard. SECURITY DEFINER so the check sees the
-- folder regardless of the caller's RLS (admin edits included).
create or replace function private.check_plan_folder()
returns trigger language plpgsql security definer set search_path to ''
as $$
declare
  v_kind text := case tg_table_name when 'routines' then 'routine' else 'meal_plan' end;
begin
  if new.folder_id is null then
    return new;
  end if;
  if not exists (
    select 1 from public.plan_folders f
    where f.id = new.folder_id
      and f.trainer_id = new.trainer_id
      and f.kind = v_kind
  ) then
    raise exception 'Carpeta inválida' using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function private.check_plan_folder() from public, anon, authenticated;

drop trigger if exists routines_check_folder on public.routines;
create trigger routines_check_folder
  before insert or update of folder_id, trainer_id on public.routines
  for each row execute function private.check_plan_folder();

drop trigger if exists meal_plans_check_folder on public.meal_plans;
create trigger meal_plans_check_folder
  before insert or update of folder_id, trainer_id on public.meal_plans
  for each row execute function private.check_plan_folder();

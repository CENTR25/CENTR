-- Trainer lead forms ("Formulario de solicitud").
--
-- Each trainer builds ONE public request form (replaces the Google Form in their
-- Instagram bio). The public page prgs.app/s/<slug> reads and submits it ONLY
-- through the `lead-form` Edge Function (service role): anon never touches
-- these tables directly. Trainers manage their own form and read/triage their
-- own leads under RLS.

create table if not exists public.lead_forms (
  id uuid primary key default gen_random_uuid(),
  trainer_id uuid not null unique references public.trainers(id) on delete cascade,
  slug text not null unique
    check (slug ~ '^[a-z0-9](?:[a-z0-9-]{1,38})[a-z0-9]$'),
  title text not null default 'Solicitá más información'
    check (char_length(title) between 1 and 120),
  description text check (description is null or char_length(description) <= 1000),
  -- Same shape as intake_form_schemas field DTOs:
  -- [{key,label,type,required,options,allow_other,helper,placeholder}]
  fields jsonb not null default '[]'::jsonb
    check (jsonb_typeof(fields) = 'array' and jsonb_array_length(fields) <= 30),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.leads (
  id uuid primary key default gen_random_uuid(),
  trainer_id uuid not null references public.trainers(id) on delete cascade,
  form_id uuid references public.lead_forms(id) on delete set null,
  responses jsonb not null default '{}'::jsonb,
  -- Denormalized from responses for the inbox list / contact buttons.
  name text,
  email text,
  phone text,
  instagram text,
  status text not null default 'new'
    check (status in ('new', 'contacted', 'archived', 'converted')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists leads_trainer_created_idx
  on public.leads (trainer_id, created_at desc);

-- Rate-limit ledger for the public submit (hashed IP, never the raw address).
create table if not exists public.lead_submit_attempts (
  id bigint generated always as identity primary key,
  ip_hash text not null,
  form_id uuid,
  created_at timestamptz not null default now()
);
create index if not exists lead_submit_attempts_ip_idx
  on public.lead_submit_attempts (ip_hash, created_at desc);

alter table public.lead_forms enable row level security;
alter table public.leads enable row level security;
alter table public.lead_submit_attempts enable row level security; -- service role only

-- lead_forms: the trainer owns theirs; admin may read.
drop policy if exists lead_forms_own on public.lead_forms;
create policy lead_forms_own on public.lead_forms
  for all to authenticated
  using (trainer_id = (select private.my_trainer_id()))
  with check (trainer_id = (select private.my_trainer_id()));

drop policy if exists lead_forms_admin_read on public.lead_forms;
create policy lead_forms_admin_read on public.lead_forms
  for select to authenticated
  using ((select private.get_role()) = 'admin');

-- leads: trainer reads + triages (status) their own; inserts come only from
-- the Edge Function (service role). No client INSERT policy on purpose.
drop policy if exists leads_own_read on public.leads;
create policy leads_own_read on public.leads
  for select to authenticated
  using (trainer_id = (select private.my_trainer_id()));

drop policy if exists leads_own_update on public.leads;
create policy leads_own_update on public.leads
  for update to authenticated
  using (trainer_id = (select private.my_trainer_id()))
  with check (trainer_id = (select private.my_trainer_id()));

drop policy if exists leads_own_delete on public.leads;
create policy leads_own_delete on public.leads
  for delete to authenticated
  using (trainer_id = (select private.my_trainer_id()));

drop policy if exists leads_admin_read on public.leads;
create policy leads_admin_read on public.leads
  for select to authenticated
  using ((select private.get_role()) = 'admin');

-- Trainers may only change a lead's status (responses are what the person sent).
revoke update on public.leads from authenticated;
grant update (status, updated_at) on public.leads to authenticated;
revoke all on public.leads from anon;
revoke all on public.lead_forms from anon;
revoke all on public.lead_submit_attempts from anon, authenticated;

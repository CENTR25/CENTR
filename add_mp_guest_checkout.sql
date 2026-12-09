-- Landing pay-first checkout (2026-12-09).
-- A visitor picks a plan on prgs.app, enters name + email, pays on Mercado
-- Pago, and only AFTER MP confirms the payment (webhook/reconcile) is the
-- trainer account created, the plan bound and the registration email sent.
-- Service role only: RLS on, no client policies.

create table if not exists public.mp_checkouts (
  id uuid primary key default gen_random_uuid(),
  email text not null check (char_length(email) between 3 and 254),
  name text not null check (char_length(name) between 1 and 120),
  plan_id uuid not null references public.subscription_plans(id),
  mp_env text not null check (mp_env in ('test', 'prod')),
  mp_preapproval_id text unique,
  -- pending   = waiting for payment
  -- claiming  = a webhook is provisioning the account (short-lived lock)
  -- claimed   = account + subscription created
  -- needs_review = email belongs to a non-trainer account (admin decides)
  -- cancelled = abandoned / MP call failed
  status text not null default 'pending'
    check (status in ('pending', 'claiming', 'claimed', 'needs_review', 'cancelled')),
  ip_hash text,
  claimed_user_id uuid references public.profiles(id) on delete set null,
  invite_sent boolean,
  claimed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists mp_checkouts_email_created_idx on public.mp_checkouts (email, created_at desc);
create index if not exists mp_checkouts_ip_created_idx on public.mp_checkouts (ip_hash, created_at desc);
create index if not exists mp_checkouts_open_idx on public.mp_checkouts (status, created_at) where status in ('pending', 'claiming');

alter table public.mp_checkouts enable row level security;
revoke all on public.mp_checkouts from anon, authenticated;

create or replace function public.mp_checkouts_touch() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists mp_checkouts_touch on public.mp_checkouts;
create trigger mp_checkouts_touch before update on public.mp_checkouts
  for each row execute function public.mp_checkouts_touch();

-- Landing advertises "Hasta 15 alumnos" for Standard (Plan Básico).
update public.subscription_plans set max_students = 15
 where id = '66761808-b8f9-4cc9-83c4-e320bfaad3b9' and max_students = 10;

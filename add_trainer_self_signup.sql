-- Trainer self-signup from the landing ("Probar gratis"), via the public
-- trainer-signup edge function. Attempts are logged (hashed IP only) so the
-- function can rate-limit per IP and globally. Service role only: RLS on,
-- no policies, no grants.
create table if not exists public.trainer_signup_attempts (
  id bigint generated always as identity primary key,
  ip_hash text not null,
  created_at timestamptz not null default now()
);
create index if not exists trainer_signup_attempts_ip_time
  on public.trainer_signup_attempts (ip_hash, created_at desc);
create index if not exists trainer_signup_attempts_time
  on public.trainer_signup_attempts (created_at desc);
alter table public.trainer_signup_attempts enable row level security;
revoke all on public.trainer_signup_attempts from anon, authenticated;

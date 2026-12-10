-- Link-only subscription plans: hidden plans are not listed to trainers
-- (Elegir plan) but can still be bought through their landing payment link
-- (https://prgs.app/?plan=<id>). Admins see and manage them as usual.
alter table public.subscription_plans
  add column if not exists is_hidden boolean not null default false;

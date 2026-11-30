-- Trainer-scoped favorite meal options (reusable when building meal plans).
-- Columns mirror meal_plan_items (meal_title, meal_description, calories, macros,
-- image_url) so a favorite can be copied into a plan item 1:1.
-- macros shape: {"p":num,"c":num,"f":num,"notes":text?,
--   "items":[{"name":text,"qty":text,"kcal":num,"p":num,"c":num,"f":num}]}
create table if not exists public.favorite_meals (
  id uuid primary key default gen_random_uuid(),
  trainer_id uuid not null references public.trainers(id) on delete cascade,
  title text not null,
  description text,
  calories integer,
  macros jsonb,
  image_url text,
  created_at timestamptz not null default now()
);

create index if not exists favorite_meals_trainer_idx on public.favorite_meals (trainer_id, created_at desc);

alter table public.favorite_meals enable row level security;

create policy favorite_meals_select on public.favorite_meals for select to authenticated
  using (trainer_id = (select private.my_trainer_id()));
create policy favorite_meals_insert on public.favorite_meals for insert to authenticated
  with check (trainer_id = (select private.my_trainer_id()));
create policy favorite_meals_update on public.favorite_meals for update to authenticated
  using (trainer_id = (select private.my_trainer_id()))
  with check (trainer_id = (select private.my_trainer_id()));
create policy favorite_meals_delete on public.favorite_meals for delete to authenticated
  using (trainer_id = (select private.my_trainer_id()));

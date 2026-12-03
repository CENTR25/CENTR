-- What the student actually ate for a ticked meal: the option's food lines
-- with the quantities the student adjusted after marking it done, shaped like
-- meal_plan_items.macros.items: [{name, qty, kcal, p, c, f}]. NULL = ate the
-- plan as written. Lives on the completion row so it is per-student, per-day,
-- and is dropped when the meal is unticked.
-- RLS: covered by meal_completions_own (ALL, athlete_id = my_athlete_id()) and
-- meal_completions_trainer_read.
alter table public.meal_completions
  add column if not exists items jsonb;

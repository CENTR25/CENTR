-- When a trainer personalizes a template meal plan for one student, each
-- copied option records the template option it came from. The plan screen
-- uses it to apply an edit/delete/reorder that triggered the personalization
-- to the student's COPY instead of the template (relate by key, not by
-- position/title). NULL for options not created by personalization.
-- RLS: covered by the existing meal_plan_items policies.
alter table public.meal_plan_items
  add column if not exists cloned_from_item uuid
    references public.meal_plan_items(id) on delete set null;

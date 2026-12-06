-- Meal plans may span more than a week (trainer "+" day pill). The original
-- CHECK capped meal_plan_items.day_number at 7, so Día 8+ failed with 23514.
-- New cap: 31 (a month of distinct days) - generous for real plans while still
-- rejecting garbage values. Idempotent.
ALTER TABLE public.meal_plan_items
  DROP CONSTRAINT IF EXISTS meal_plan_items_day_number_check;
ALTER TABLE public.meal_plan_items
  ADD CONSTRAINT meal_plan_items_day_number_check
  CHECK (day_number >= 1 AND day_number <= 31);

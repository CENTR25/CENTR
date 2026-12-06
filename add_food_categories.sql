-- Admin-managed food categories (Banco de alimentos -> Ingredientes).
-- foods.category stays a text label (existing convention); this table is the
-- source of the category list (chips, pickers, CSV matching). The fixed
-- CHECK is replaced by a length check so custom names are allowed.

CREATE TABLE IF NOT EXISTS public.food_categories (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name       text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 60),
  sort_order integer NOT NULL DEFAULT 1000,
  is_builtin boolean NOT NULL DEFAULT false,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS food_categories_name_lower_key
  ON public.food_categories (lower(btrim(name)));

INSERT INTO public.food_categories (name, sort_order, is_builtin) VALUES
  ('Proteínas', 10, true),
  ('Carbohidratos y cereales', 20, true),
  ('Frutas', 30, true),
  ('Verduras', 40, true),
  ('Grasas y aceites', 50, true),
  ('Frutos secos', 60, true),
  ('Lácteos', 70, true),
  ('Suplementos deportivos', 80, true),
  ('Preparados', 90, true),
  ('Productos argentinos', 100, true),
  ('Otros', 110, true)
ON CONFLICT DO NOTHING;

ALTER TABLE public.food_categories ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS food_categories_select ON public.food_categories;
CREATE POLICY food_categories_select ON public.food_categories
  FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS food_categories_admin_insert ON public.food_categories;
CREATE POLICY food_categories_admin_insert ON public.food_categories
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT private.get_role()) = 'admin'
    AND is_builtin = false
    AND created_by = (SELECT auth.uid())
  );

-- Same guard every other table has (blocked students see nothing).
DROP POLICY IF EXISTS blocked_student_denied ON public.food_categories;
CREATE POLICY blocked_student_denied ON public.food_categories
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (NOT (SELECT private.i_am_blocked()))
  WITH CHECK (NOT (SELECT private.i_am_blocked()));

-- No direct UPDATE/DELETE policies: rename/delete go through the admin-only
-- functions below so foods using the label are handled atomically.

-- Free-form labels, but never empty/huge.
ALTER TABLE public.foods DROP CONSTRAINT IF EXISTS foods_category_check;
ALTER TABLE public.foods DROP CONSTRAINT IF EXISTS foods_category_len_check;
ALTER TABLE public.foods ADD CONSTRAINT foods_category_len_check
  CHECK (char_length(btrim(category)) BETWEEN 1 AND 60);

-- Rename a custom category and re-label every food that uses it (including
-- trainer-private rows, which admin RLS cannot touch directly).
CREATE OR REPLACE FUNCTION public.rename_food_category(p_id uuid, p_name text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_old text;
  v_builtin boolean;
  v_new text := btrim(coalesce(p_name, ''));
BEGIN
  IF (SELECT private.get_role()) IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501';
  END IF;
  IF char_length(v_new) NOT BETWEEN 1 AND 60 THEN
    RAISE EXCEPTION 'invalid name' USING ERRCODE = '22023';
  END IF;
  SELECT name, is_builtin INTO v_old, v_builtin
    FROM public.food_categories WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'category not found' USING ERRCODE = 'P0002';
  END IF;
  IF v_builtin THEN
    RAISE EXCEPTION 'built-in category cannot be renamed' USING ERRCODE = '42501';
  END IF;
  UPDATE public.food_categories SET name = v_new WHERE id = p_id;
  UPDATE public.foods SET category = v_new WHERE category = v_old;
END;
$$;

-- Delete a custom category only when no food uses it (blocked otherwise).
CREATE OR REPLACE FUNCTION public.delete_food_category(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_old text;
  v_builtin boolean;
  v_used integer;
BEGIN
  IF (SELECT private.get_role()) IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501';
  END IF;
  SELECT name, is_builtin INTO v_old, v_builtin
    FROM public.food_categories WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'category not found' USING ERRCODE = 'P0002';
  END IF;
  IF v_builtin THEN
    RAISE EXCEPTION 'built-in category cannot be deleted' USING ERRCODE = '42501';
  END IF;
  SELECT count(*) INTO v_used FROM public.foods WHERE category = v_old;
  IF v_used > 0 THEN
    RAISE EXCEPTION 'category in use by % foods', v_used USING ERRCODE = '23503';
  END IF;
  DELETE FROM public.food_categories WHERE id = p_id;
END;
$$;

REVOKE ALL ON FUNCTION public.rename_food_category(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.delete_food_category(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rename_food_category(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_food_category(uuid) TO authenticated;

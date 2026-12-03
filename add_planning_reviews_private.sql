-- The trainer's end-of-block review note must not be readable by the student.
-- athlete_routines is readable by the student (own rows, every column), so
-- the note moves to its own table that only the athlete's trainer (or an
-- admin) can read or write. athlete_routines keeps reviewed_at (status only).
-- Supersedes athlete_routines.review_note from add_routine_planning.sql
-- (dropped here; it was never written by a released app version).

create table if not exists public.planning_reviews (
  athlete_routine_id uuid primary key
    references public.athlete_routines(id) on delete cascade,
  note text not null,
  updated_at timestamptz not null default now()
);

alter table public.planning_reviews enable row level security;

drop policy if exists planning_reviews_trainer on public.planning_reviews;
create policy planning_reviews_trainer on public.planning_reviews
  for all to authenticated
  using (
    exists (select 1 from public.athlete_routines ar
            where ar.id = planning_reviews.athlete_routine_id
              and (select private.trains_athlete(ar.athlete_id)))
    or (select private.get_role()) = 'admin'
  )
  with check (
    exists (select 1 from public.athlete_routines ar
            where ar.id = planning_reviews.athlete_routine_id
              and (select private.trains_athlete(ar.athlete_id)))
    or (select private.get_role()) = 'admin'
  );

revoke all on public.planning_reviews from anon;

alter table public.athlete_routines drop column if exists review_note;

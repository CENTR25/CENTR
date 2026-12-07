-- Trainer check-in review + feedback.
--
-- Adds review state and trainer feedback to check_ins and exposes ONE write path
-- for them: the SECURITY DEFINER RPC public.review_check_in(). Students can read
-- these columns (they already read their own check-ins) but can never write them.
--
-- Why not RLS alone: the existing "Users manage own check_ins" policy is
-- FOR ALL with no column scoping, and `authenticated` holds table-level
-- INSERT/UPDATE, so a student could otherwise PATCH their own trainer_feedback.
-- Trainers and students share the same DB role, so column grants alone cannot
-- tell them apart either. Design:
--   1. Table-level INSERT/UPDATE is revoked from authenticated + anon and
--      re-granted ONLY on the pre-existing columns (insert flow, trainer
--      assigned_date edit keep working unchanged).
--   2. The four new columns are therefore not writable by any client role.
--   3. review_check_in() (definer, search_path '') is the only writer. It checks
--      the caller owns the athlete (athletes.trainer_id = private.my_trainer_id())
--      or is admin, validates input, stamps server-side time/identity, and
--      notifies the student in the same transaction.
-- NOTE: any FUTURE column on check_ins that clients must write needs an explicit
-- column grant (table-level grants no longer cover new columns).

alter table public.check_ins
  add column if not exists reviewed_at timestamptz,
  add column if not exists reviewed_by uuid references auth.users(id) on delete set null,
  add column if not exists trainer_feedback text,
  add column if not exists feedback_at timestamptz;

comment on column public.check_ins.reviewed_at is
  'When the trainer marked this check-in reviewed (NULL = pending review). Written only by review_check_in().';
comment on column public.check_ins.trainer_feedback is
  'Free-text feedback from the trainer, visible to the student. Written only by review_check_in().';

-- Everything submitted before this feature counts as already reviewed, so
-- existing students do not all light up as "Por revisar" on release.
update public.check_ins
   set reviewed_at = created_at
 where reviewed_at is null;

-- Dashboard "pending review" lookup: latest check-ins per user, newest first.
create index if not exists check_ins_user_created_idx
  on public.check_ins (user_id, created_at desc);

-- ---- column-level write grants (new columns deliberately excluded) ---------
revoke insert, update on public.check_ins from authenticated, anon;
grant insert (id, user_id, photo_url, photo_urls, comment, created_at, assigned_date)
  on public.check_ins to authenticated;
grant update (id, user_id, photo_url, photo_urls, comment, created_at, assigned_date)
  on public.check_ins to authenticated;

-- ---- the single write path --------------------------------------------------
create or replace function public.review_check_in(
  p_check_in_id uuid,
  p_feedback text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_owner uuid;
  v_feedback text := nullif(btrim(p_feedback), '');
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select ci.user_id into v_owner
    from public.check_ins ci
   where ci.id = p_check_in_id;

  -- Same error for "missing" and "not yours": no existence oracle.
  if v_owner is null
     or not (
       (select private.get_role()) = 'admin'
       or exists (
         select 1
           from public.athletes a
          where a.user_id = v_owner
            and a.trainer_id = (select private.my_trainer_id())
       )
     )
  then
    raise exception 'check-in not found' using errcode = 'P0002';
  end if;

  if v_feedback is not null and char_length(v_feedback) > 2000 then
    raise exception 'feedback too long (max 2000 characters)' using errcode = '22001';
  end if;

  update public.check_ins
     set reviewed_at = coalesce(reviewed_at, now()),
         reviewed_by = coalesce(reviewed_by, v_uid),
         trainer_feedback = case when v_feedback is not null then v_feedback else trainer_feedback end,
         feedback_at = case when v_feedback is not null then now() else feedback_at end
   where id = p_check_in_id;

  if v_feedback is not null then
    insert into public.notifications (user_id, type, title, message, data, is_read)
    values (
      v_owner,
      'general',
      'Feedback de tu entrenador',
      left(v_feedback, 140),
      jsonb_build_object('kind', 'check_in_feedback', 'check_in_id', p_check_in_id),
      false
    );
  end if;
end;
$$;

revoke all on function public.review_check_in(uuid, text) from public, anon;
grant execute on function public.review_check_in(uuid, text) to authenticated;

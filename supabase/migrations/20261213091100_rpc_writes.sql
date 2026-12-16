-- 20261213091100_rpc_writes.sql
-- Multi-row RPCs that must run atomically.
-- SECURITY INVOKER: RLS and auth.uid() still apply.

create or replace function public.copy_budgets(p_from_month date, p_to_month date)
returns integer
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_from   date := date_trunc('month', p_from_month)::date;
  v_to     date := date_trunc('month', p_to_month)::date;
  v_copied integer;
begin
  if v_from = v_to then
    return 0;
  end if;

  with inserted as (
    insert into public.budgets (user_id, category_id, month, limit_amount, alert_threshold)
    select b.user_id, b.category_id, v_to, b.limit_amount, b.alert_threshold
    from public.budgets b
    where b.user_id = (select auth.uid())
      and b.month = v_from
      and b.deleted_at is null
    -- Bare ON CONFLICT: the unique index is partial, so PostgREST-style
    -- column inference would not match it.
    on conflict do nothing
    returning 1
  )
  select count(*)::integer into v_copied from inserted;

  return coalesce(v_copied, 0);
end;
$$;

comment on function public.copy_budgets(date, date) is
  'Copies live budgets from one month to another, skipping duplicates. Returns rows inserted.';


create or replace function public.delete_category(p_id uuid, p_reassign_to uuid default null)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  -- Predefined categories (user_id null) are rejected here as well as by RLS.
  if not exists (
    select 1
    from public.categories c
    where c.id = p_id
      and c.user_id = v_uid
      and c.deleted_at is null
  ) then
    raise exception 'category % not found or not owned by caller', p_id
      using errcode = 'P0002';
  end if;

  if p_reassign_to is not null then
    if p_reassign_to = p_id then
      raise exception 'cannot reassign to the category being deleted'
        using errcode = '22023';
    end if;

    if not exists (
      select 1
      from public.categories c
      where c.id = p_reassign_to
        and (c.user_id = v_uid or c.user_id is null)
        and c.deleted_at is null
    ) then
      raise exception 'reassign target % not found', p_reassign_to
        using errcode = 'P0002';
    end if;
  end if;

  -- Reassign or clear transactions. Soft-deleted rows are included so
  -- history never points at a removed category.
  update public.transactions
     set category_id = p_reassign_to,
         updated_at  = now()
   where user_id = v_uid
     and category_id = p_id;

  -- No user_id on these tables: RLS limits the update to the caller's rows.
  update public.receipt_items
     set category_id = null,
         updated_at  = now()
   where category_id = p_id;

  update public.savings_suggestions
     set category_id = null,
         updated_at  = now()
   where user_id = v_uid
     and category_id = p_id;

  -- The category's budgets are removed (soft deleted so sync propagates).
  update public.budgets
     set deleted_at = now(),
         updated_at = now()
   where user_id = v_uid
     and category_id = p_id
     and deleted_at is null;

  update public.categories
     set deleted_at = now(),
         updated_at = now()
   where id = p_id
     and user_id = v_uid;
end;
$$;

comment on function public.delete_category(uuid, uuid) is
  'Soft-deletes a custom category, reassigns its transactions and removes its budgets.';

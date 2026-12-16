-- 20261213091200_rpc_delete_cascades.sql
-- Deletes that touch more than one table must run atomically, so they are RPCs
-- rather than plain PATCHes. BACKEND.md 6.3 and 6.5 promise that deleting a
-- transaction also deletes its receipts, and that deleting a receipt deletes
-- its items. The foreign keys are `on delete cascade` / `on delete set null`,
-- but every delete in this app is soft, so the FK actions never fire. These
-- functions do the cascade explicitly, the same way delete_category does.
--
-- SECURITY INVOKER: RLS and auth.uid() still apply.

create or replace function public.delete_receipt(p_id uuid)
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

  if not exists (
    select 1
    from public.receipts r
    where r.id = p_id
      and r.user_id = v_uid
      and r.deleted_at is null
  ) then
    raise exception 'receipt % not found or not owned by caller', p_id
      using errcode = 'P0002';
  end if;

  -- Items first: once the receipt is soft-deleted its items would still be
  -- readable (RLS checks ownership only), so the order is cosmetic but keeps
  -- the cascade obvious.
  update public.receipt_items
     set deleted_at = now(),
         updated_at = now()
   where receipt_id = p_id
     and deleted_at is null;

  update public.receipts
     set deleted_at = now(),
         updated_at = now()
   where id = p_id
     and user_id = v_uid
     and deleted_at is null;
end;
$$;

comment on function public.delete_receipt(uuid) is
  'Soft-deletes a receipt and its items. The caller deletes the Storage object with storage_path.';


create or replace function public.delete_transaction(p_id uuid)
returns table (
  receipt_id   uuid,
  storage_path text
)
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

  if not exists (
    select 1
    from public.transactions t
    where t.id = p_id
      and t.user_id = v_uid
      and t.deleted_at is null
  ) then
    raise exception 'transaction % not found or not owned by caller', p_id
      using errcode = 'P0002';
  end if;

  update public.receipt_items i
     set deleted_at = now(),
         updated_at = now()
    from public.receipts r
   where i.receipt_id = r.id
     and r.transaction_id = p_id
     and r.user_id = v_uid
     and i.deleted_at is null;

  -- Returns one row per cascaded receipt so the client can delete the matching
  -- Storage objects. SQL cannot touch Storage itself.
  return query
    update public.receipts r
       set deleted_at = now(),
           updated_at = now()
     where r.transaction_id = p_id
       and r.user_id = v_uid
       and r.deleted_at is null
    returning r.id, r.storage_path;

  update public.transactions t
     set deleted_at = now(),
         updated_at = now()
   where t.id = p_id
     and t.user_id = v_uid
     and t.deleted_at is null;
end;
$$;

comment on function public.delete_transaction(uuid) is
  'Soft-deletes a transaction, its receipts and their items. Returns the cascaded receipts (id, storage_path) for file cleanup.';

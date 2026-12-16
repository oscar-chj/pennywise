-- 20261213091500_apply_receipt_extraction.sql
-- The two write paths that must be atomic, which PostgREST cannot express:
-- replacing a receipt's items and replacing a user's "new" savings batch.
-- Both are SECURITY INVOKER so RLS still applies, and both take an advisory
-- lock so a concurrent run gets a stable error instead of interleaving.

create or replace function public.apply_receipt_extraction(
  p_receipt_id uuid,
  p_merchant   text,
  p_date       date,
  p_total      numeric,
  p_items      jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_items   jsonb;
  v_receipt jsonb;
begin
  if not exists (
    select 1
      from public.receipts r
     where r.id = p_receipt_id
       and r.user_id = (select auth.uid())
       and r.deleted_at is null
  ) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;

  if not pg_try_advisory_xact_lock(hashtextextended(p_receipt_id::text, 0)) then
    raise exception 'receipt_busy' using errcode = 'P0001';
  end if;

  -- Re-runs replace the previous extraction rather than appending to it.
  update public.receipt_items
     set deleted_at = now(), updated_at = now()
   where receipt_id = p_receipt_id
     and deleted_at is null;

  with inserted as (
    insert into public.receipt_items (receipt_id, name, quantity, price, category_id)
    select p_receipt_id,
           btrim(i->>'name'),
           (i->>'quantity')::numeric,
           (i->>'price')::numeric,
           nullif(i->>'category_id', '')::uuid
      from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) i
    returning *
  )
  select coalesce(jsonb_agg(to_jsonb(inserted)), '[]'::jsonb)
    into v_items
    from inserted;

  update public.receipts as r
     set merchant        = p_merchant,
         extracted_date  = p_date,
         extracted_total = p_total,
         ocr_status      = 'done',
         updated_at      = now()
   where r.id = p_receipt_id
  returning to_jsonb(r) into v_receipt;

  return jsonb_build_object('receipt', v_receipt, 'items', v_items);
end;
$$;

comment on function public.apply_receipt_extraction(uuid, text, date, numeric, jsonb) is
  'Replaces a receipt''s items and stored extraction in one transaction. Raises not_found / receipt_busy.';

revoke all on function public.apply_receipt_extraction(uuid, text, date, numeric, jsonb) from public;
grant execute on function public.apply_receipt_extraction(uuid, text, date, numeric, jsonb) to authenticated;


create or replace function public.replace_savings_suggestions(p_items jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_uid  uuid := (select auth.uid());
  v_rows jsonb;
begin
  if v_uid is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;

  if not pg_try_advisory_xact_lock(hashtextextended(v_uid::text, 0)) then
    raise exception 'generation_busy' using errcode = 'P0001';
  end if;

  -- Only the unread batch is replaced; dismissed/applied history stays.
  update public.savings_suggestions
     set deleted_at = now(), updated_at = now()
   where user_id = v_uid
     and status = 'new'
     and deleted_at is null;

  with inserted as (
    insert into public.savings_suggestions
      (user_id, title, description, suggestion_type, category_id, estimated_saving, period)
    select v_uid,
           btrim(i->>'title'),
           btrim(i->>'description'),
           i->>'suggestion_type',
           nullif(i->>'category_id', '')::uuid,
           (i->>'estimated_saving')::numeric,
           i->>'period'
      from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) i
    returning *
  )
  select coalesce(jsonb_agg(to_jsonb(inserted)), '[]'::jsonb)
    into v_rows
    from inserted;

  return v_rows;
end;
$$;

comment on function public.replace_savings_suggestions(jsonb) is
  'Soft-deletes the caller''s new suggestions and inserts the given batch. Raises not_found / generation_busy.';

revoke all on function public.replace_savings_suggestions(jsonb) from public;
grant execute on function public.replace_savings_suggestions(jsonb) to authenticated;

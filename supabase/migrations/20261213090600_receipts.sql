-- 20261213090600_receipts.sql
-- Receipt metadata. The image itself lives in the private `receipts` Storage
-- bucket (see 20261213090900_storage_receipts.sql); this row is created
-- offline and the image uploads later.
--
-- A receipt may exist before its transaction, hence transaction_id is
-- nullable and ON DELETE SET NULL.

create table public.receipts (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  transaction_id   uuid references public.transactions (id) on delete set null,
  storage_path     text,
  merchant         text,
  extracted_date   date,
  extracted_total  numeric(12, 2),
  ocr_status       text not null default 'none',
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,

  constraint receipts_ocr_status_valid
    check (ocr_status in ('none', 'pending', 'done', 'failed')),
  constraint receipts_extracted_total_non_negative
    check (extracted_total is null or extracted_total >= 0),
  constraint receipts_merchant_length
    check (merchant is null or char_length(btrim(merchant)) between 1 and 120)
);

comment on table public.receipts is
  'Receipt rows. Image path is {user_id}/{receipt_id}.jpg in the receipts bucket.';

create index receipts_user_transaction_idx
  on public.receipts (user_id, transaction_id)
  where deleted_at is null;

-- getPendingOcrReceipts / retry queue.
create index receipts_user_ocr_status_idx
  on public.receipts (user_id, ocr_status)
  where deleted_at is null;

-- Incremental sync pulls order by updated_at.
create index receipts_updated_at_idx on public.receipts (updated_at);

alter table public.receipts enable row level security;

create policy "receipts: owner can select" on public.receipts
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy "receipts: owner can insert" on public.receipts
  for insert to authenticated
  with check (user_id = (select auth.uid()));

create policy "receipts: owner can update" on public.receipts
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "receipts: owner can delete" on public.receipts
  for delete to authenticated
  using (user_id = (select auth.uid()));

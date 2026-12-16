-- 20261213090700_receipt_items.sql
-- Line items extracted from a receipt.
-- No user_id here: ownership is checked through the parent receipt in RLS.

create table public.receipt_items (
  id          uuid primary key default gen_random_uuid(),
  receipt_id  uuid not null references public.receipts (id) on delete cascade,
  name        text not null,
  quantity    numeric(10, 3),
  price       numeric(12, 2) not null,
  category_id uuid references public.categories (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,

  constraint receipt_items_name_length
    check (char_length(btrim(name)) between 1 and 120),
  constraint receipt_items_quantity_positive
    check (quantity is null or quantity > 0),
  constraint receipt_items_price_non_negative
    check (price >= 0)
);

comment on table public.receipt_items is
  'Receipt line items. Owned via receipts.user_id; cascades on receipt delete.';

create index receipt_items_receipt_idx
  on public.receipt_items (receipt_id)
  where deleted_at is null;

-- Incremental sync pulls order by updated_at.
create index receipt_items_updated_at_idx on public.receipt_items (updated_at);

alter table public.receipt_items enable row level security;

-- Ownership is always "the parent receipt belongs to me".
create policy "receipt_items: owner can select" on public.receipt_items
  for select to authenticated
  using (
    exists (
      select 1
      from public.receipts r
      where r.id = receipt_items.receipt_id
        and r.user_id = (select auth.uid())
    )
  );

create policy "receipt_items: owner can insert" on public.receipt_items
  for insert to authenticated
  with check (
    exists (
      select 1
      from public.receipts r
      where r.id = receipt_items.receipt_id
        and r.user_id = (select auth.uid())
    )
  );

create policy "receipt_items: owner can update" on public.receipt_items
  for update to authenticated
  using (
    exists (
      select 1
      from public.receipts r
      where r.id = receipt_items.receipt_id
        and r.user_id = (select auth.uid())
    )
  )
  with check (
    exists (
      select 1
      from public.receipts r
      where r.id = receipt_items.receipt_id
        and r.user_id = (select auth.uid())
    )
  );

create policy "receipt_items: owner can delete" on public.receipt_items
  for delete to authenticated
  using (
    exists (
      select 1
      from public.receipts r
      where r.id = receipt_items.receipt_id
        and r.user_id = (select auth.uid())
    )
  );

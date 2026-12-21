-- 20261213090400_transactions.sql
-- Income and expense records. `amount` is always positive; `type` carries the
-- sign. Deletes are soft so they propagate through sync.

create extension if not exists pg_trgm with schema extensions;

create table public.transactions (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  type             text not null,
  amount           numeric(12, 2) not null,
  transaction_date date not null,
  category_id      uuid references public.categories (id) on delete set null,
  note             text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,

  constraint transactions_type_valid
    check (type in ('income', 'expense')),
  constraint transactions_amount_positive
    check (amount > 0),
  -- Note is capped at 500 characters in both the app and the DB. There is no
  -- separate word-count rule.
  constraint transactions_note_length
    check (note is null or char_length(note) <= 500)
);

comment on table public.transactions is
  'Income and expense entries. Do not read rows where deleted_at is not null.';

create index transactions_user_date_idx
  on public.transactions (user_id, transaction_date desc)
  where deleted_at is null;

create index transactions_user_category_idx
  on public.transactions (user_id, category_id)
  where deleted_at is null;

create index transactions_user_type_idx
  on public.transactions (user_id, type)
  where deleted_at is null;

-- Supports getTransactions(search_note) which uses ILIKE.
create index transactions_note_trgm_idx
  on public.transactions
  using gin (note extensions.gin_trgm_ops)
  where deleted_at is null;

-- Incremental sync pulls order by updated_at.
create index transactions_updated_at_idx on public.transactions (updated_at);

alter table public.transactions enable row level security;

create policy "transactions: owner can select" on public.transactions
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy "transactions: owner can insert" on public.transactions
  for insert to authenticated
  with check (user_id = (select auth.uid()));

create policy "transactions: owner can update" on public.transactions
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "transactions: owner can delete" on public.transactions
  for delete to authenticated
  using (user_id = (select auth.uid()));

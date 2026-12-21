-- 20261213090500_budgets.sql
-- One budget per user / category / month. `category_id` null means the
-- overall monthly budget. Spent and remaining are never stored; they are
-- computed by get_budget_progress().

create table public.budgets (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  category_id     uuid references public.categories (id) on delete set null,
  month           date not null,
  limit_amount    numeric(12, 2) not null,
  alert_threshold integer not null default 80,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz,

  constraint budgets_month_is_first_day
    check (month = date_trunc('month', month)::date),
  constraint budgets_limit_positive
    check (limit_amount > 0),
  constraint budgets_alert_threshold_range
    check (alert_threshold between 1 and 100)
);

comment on table public.budgets is
  'Monthly budget per category; category_id null is the overall budget.';
comment on column public.budgets.month is
  'Always the first day of the month, e.g. 2026-12-01.';

-- Soft-deleted rows must not block re-creating a budget for the same month,
-- so uniqueness only covers live rows. NULLS NOT DISTINCT (Postgres 15+)
-- makes the overall budget (category_id null) unique too.
create unique index budgets_active_unique
  on public.budgets (user_id, category_id, month) nulls not distinct
  where deleted_at is null;

create index budgets_user_month_idx
  on public.budgets (user_id, month)
  where deleted_at is null;

-- Incremental sync pulls order by updated_at.
create index budgets_updated_at_idx on public.budgets (updated_at);

alter table public.budgets enable row level security;

create policy "budgets: owner can select" on public.budgets
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy "budgets: owner can insert" on public.budgets
  for insert to authenticated
  with check (user_id = (select auth.uid()));

create policy "budgets: owner can update" on public.budgets
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "budgets: owner can delete" on public.budgets
  for delete to authenticated
  using (user_id = (select auth.uid()));

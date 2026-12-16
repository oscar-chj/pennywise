-- 20261213091000_rpc_reads.sql
-- Read-only RPCs used by the dashboard, charts and budget screen.
-- SECURITY INVOKER so RLS still applies, and every function filters
-- user_id = auth.uid() as a second line of defence.

create or replace function public.get_summary(p_from date, p_to date)
returns table (
  total_income  numeric,
  total_expense numeric,
  balance       numeric
)
language sql
stable
security invoker
set search_path = ''
as $$
  select
    coalesce(sum(t.amount) filter (where t.type = 'income'), 0)::numeric(12, 2)  as total_income,
    coalesce(sum(t.amount) filter (where t.type = 'expense'), 0)::numeric(12, 2) as total_expense,
    (
      coalesce(sum(t.amount) filter (where t.type = 'income'), 0)
      - coalesce(sum(t.amount) filter (where t.type = 'expense'), 0)
    )::numeric(12, 2) as balance
  from public.transactions t
  where t.user_id = (select auth.uid())
    and t.deleted_at is null
    and t.transaction_date between p_from and p_to;
$$;

comment on function public.get_summary(date, date) is
  'Totals for a date range (inclusive). Matches getSummary in BACKEND.md 6.3.';


create or replace function public.get_spending_by_category(
  p_from date,
  p_to date,
  p_type text default 'expense'
)
returns table (
  category_id uuid,
  total       numeric
)
language sql
stable
security invoker
set search_path = ''
as $$
  select
    t.category_id,
    sum(t.amount)::numeric(12, 2) as total
  from public.transactions t
  where t.user_id = (select auth.uid())
    and t.deleted_at is null
    and t.type = p_type
    and t.transaction_date between p_from and p_to
  group by t.category_id
  order by total desc;
$$;

comment on function public.get_spending_by_category(date, date, text) is
  'Per-category totals for charts. Uncategorised rows come back with a null category_id.';


create or replace function public.get_monthly_totals(p_months_back integer default 6)
returns table (
  month   date,
  income  numeric,
  expense numeric
)
language sql
stable
security invoker
set search_path = ''
as $$
  with params as (
    select greatest(coalesce(p_months_back, 6), 1) as months_back
  ),
  months as (
    select generate_series(
      date_trunc('month', current_date) - make_interval(months => p.months_back - 1),
      date_trunc('month', current_date),
      interval '1 month'
    )::date as month
    from params p
  )
  select
    m.month,
    coalesce(sum(t.amount) filter (where t.type = 'income'), 0)::numeric(12, 2)  as income,
    coalesce(sum(t.amount) filter (where t.type = 'expense'), 0)::numeric(12, 2) as expense
  from months m
  left join public.transactions t
    on t.user_id = (select auth.uid())
   and t.deleted_at is null
   and t.transaction_date >= m.month
   and t.transaction_date < (m.month + interval '1 month')::date
  group by m.month
  order by m.month;
$$;

comment on function public.get_monthly_totals(integer) is
  'Income vs expense per calendar month, oldest first, including empty months.';


create or replace function public.get_budget_progress(p_month date)
returns table (
  budget_id    uuid,
  limit_amount numeric,
  spent        numeric,
  remaining    numeric,
  percent_used numeric
)
language sql
stable
security invoker
set search_path = ''
as $$
  with bounds as (
    select
      date_trunc('month', p_month)::date as month_start,
      (date_trunc('month', p_month) + interval '1 month')::date as month_end
  )
  select
    b.id,
    b.limit_amount,
    coalesce(s.spent, 0)::numeric(12, 2) as spent,
    (b.limit_amount - coalesce(s.spent, 0))::numeric(12, 2) as remaining,
    case
      when b.limit_amount > 0
        then round(coalesce(s.spent, 0) / b.limit_amount * 100, 2)
      else 0
    end as percent_used
  from public.budgets b
  cross join bounds
  left join lateral (
    select coalesce(sum(t.amount), 0) as spent
    from public.transactions t
    where t.user_id = (select auth.uid())
      and t.deleted_at is null
      and t.type = 'expense'
      and t.transaction_date >= bounds.month_start
      and t.transaction_date < bounds.month_end
      -- A null category_id on the budget means "all expenses".
      and (b.category_id is null or t.category_id = b.category_id)
  ) s on true
  where b.user_id = (select auth.uid())
    and b.deleted_at is null
    and b.month = bounds.month_start
  order by b.limit_amount desc;
$$;

comment on function public.get_budget_progress(date) is
  'Each live budget for p_month with spent, remaining and percent_used.';

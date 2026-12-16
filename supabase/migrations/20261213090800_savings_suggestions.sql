-- 20261213090800_savings_suggestions.sql
-- Written by the generate-savings Edge Function, read by the app, and the
-- user only changes `status`.

create table public.savings_suggestions (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  title            text not null,
  description      text not null,
  suggestion_type  text not null,
  category_id      uuid references public.categories (id) on delete set null,
  estimated_saving numeric(12, 2) not null,
  period           text not null default 'monthly',
  status           text not null default 'new',
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,

  constraint savings_suggestions_title_length
    check (char_length(btrim(title)) between 1 and 120),
  constraint savings_suggestions_description_length
    check (char_length(btrim(description)) between 1 and 2000),
  constraint savings_suggestions_type_valid
    check (suggestion_type in ('subscription', 'alternative', 'other')),
  constraint savings_suggestions_period_valid
    check (period in ('monthly', 'yearly')),
  constraint savings_suggestions_status_valid
    check (status in ('new', 'dismissed', 'applied')),
  constraint savings_suggestions_estimated_saving_non_negative
    check (estimated_saving >= 0)
);

comment on table public.savings_suggestions is
  'AI-generated savings advice. Only status is user-editable.';

create index savings_suggestions_user_status_idx
  on public.savings_suggestions (user_id, status, estimated_saving desc)
  where deleted_at is null;

-- Incremental sync pulls order by updated_at.
create index savings_suggestions_updated_at_idx on public.savings_suggestions (updated_at);

alter table public.savings_suggestions enable row level security;

create policy "savings_suggestions: owner can select" on public.savings_suggestions
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy "savings_suggestions: owner can insert" on public.savings_suggestions
  for insert to authenticated
  with check (user_id = (select auth.uid()));

create policy "savings_suggestions: owner can update" on public.savings_suggestions
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "savings_suggestions: owner can delete" on public.savings_suggestions
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- 20261213090000_profiles.sql
-- One row per auth user. Holds user settings, including the hourly wage
-- used for the work-hours price tag.
--
-- `updated_at` is owned by the client/repository (last-write-wins sync),
-- so there is deliberately no server-side "touch updated_at" trigger.

create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  display_name text,
  currency    text not null default 'MYR',
  hourly_wage numeric(12, 2),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),

  constraint profiles_display_name_length
    check (display_name is null or char_length(btrim(display_name)) between 1 and 80),
  constraint profiles_currency_format
    check (currency ~ '^[A-Z]{3}$'),
  constraint profiles_hourly_wage_non_negative
    check (hourly_wage is null or hourly_wage >= 0)
);

comment on table public.profiles is 'Per-user settings. Created by trigger on auth.users insert.';
comment on column public.profiles.hourly_wage is 'Used to convert prices into work hours.';

alter table public.profiles enable row level security;

-- Profiles are only ever hard-deleted together with the auth user, so there
-- is no DELETE policy: row deletion is reserved for the service role
-- (delete-account Edge Function).
create policy "profiles: owner can select" on public.profiles
  for select to authenticated
  using (id = (select auth.uid()));

create policy "profiles: owner can insert" on public.profiles
  for insert to authenticated
  with check (id = (select auth.uid()));

create policy "profiles: owner can update" on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

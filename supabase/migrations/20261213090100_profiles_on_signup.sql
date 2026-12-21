-- 20261213090100_profiles_on_signup.sql
-- Create a profile row whenever a user signs up.
-- The client also has a createProfile fallback (see BACKEND.md 6.1), but this
-- trigger is the primary path and keeps every auth user with exactly one row.
--
-- Auth must never fail because of a profile constraint: display_name from
-- user metadata is trimmed and clipped, and currency always starts as MYR.
-- The client updates both after the first login.

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name, currency)
  values (
    new.id,
    nullif(left(btrim(coalesce(new.raw_user_meta_data ->> 'display_name', '')), 80), ''),
    'MYR'
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

comment on function public.handle_new_user() is
  'Creates a public.profiles row for every new auth.users row.';

drop trigger if exists on_auth_user_created on auth.users;

create trigger on_auth_user_created
  after insert on auth.users
  for each row
  execute function public.handle_new_user();

-- Backfill for users that already existed before this migration ran.
insert into public.profiles (id, display_name, currency)
select
  u.id,
  nullif(left(btrim(coalesce(u.raw_user_meta_data ->> 'display_name', '')), 80), ''),
  'MYR'
from auth.users u
on conflict (id) do nothing;
